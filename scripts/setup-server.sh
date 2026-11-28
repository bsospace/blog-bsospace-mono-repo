#!/usr/bin/env bash
#
# One-time server setup for the blog blue/green pipeline. Run as root on
# tangloaddd:
#
#   sudo bash scripts/setup-server.sh
#
# It is idempotent. It does NOT print any secret.

set -euo pipefail

DEPLOY_USER="${DEPLOY_USER:-runner}"
DEPLOY_GROUP="${DEPLOY_GROUP:-$DEPLOY_USER}"
DEPLOY_DIR="${DEPLOY_DIR:-/home/runner/blog-bsospace}"
NGINX_UPSTREAM="${NGINX_UPSTREAM:-/etc/nginx/conf.d/blog-upstream.conf}"
NGINX_SITE="${NGINX_SITE:-/etc/nginx/sites-available/bso-services}"
NGINX_BIN="${NGINX_BIN:-/usr/sbin/nginx}"
LEGACY_DIR="${LEGACY_DIR:-/home/bom/app/bsospace/blog-bsospace}"

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

[[ "$(id -u)" -eq 0 ]] || die "run this as root"
id "$DEPLOY_USER" >/dev/null || die "user $DEPLOY_USER does not exist"
[[ -x "$NGINX_BIN" ]] || die "$NGINX_BIN is not an executable"
[[ -f "$NGINX_SITE" ]] || die "$NGINX_SITE does not exist"

log "Creating deploy directory $DEPLOY_DIR"
install -d -o "$DEPLOY_USER" -g "$DEPLOY_GROUP" -m 755 "$DEPLOY_DIR"

if [[ -f "$DEPLOY_DIR/.env" ]]; then
	log ".env already present (left untouched)"
elif [[ -f "$LEGACY_DIR/.env" ]]; then
	log "Seeding .env from $LEGACY_DIR (server-side secrets)"
	install -o "$DEPLOY_USER" -g "$DEPLOY_GROUP" -m 600 "$LEGACY_DIR/.env" "$DEPLOY_DIR/.env"
else
	log "WARNING: no .env found; copy the production .env to $DEPLOY_DIR/.env before deploying"
fi

# Rotate the SearXNG secret once. The historical value was committed to a public
# repository, and compose would otherwise fall back to "default".
if [[ -f "$DEPLOY_DIR/.env" && ! -f "$DEPLOY_DIR/.searxng-secret-rotated" ]]; then
	log "Generating a new SEARXNG_SECRET"
	secret="$(openssl rand -hex 32)"
	python3 - "$DEPLOY_DIR/.env" "$secret" <<'PY'
import pathlib, sys

path = pathlib.Path(sys.argv[1])
secret = sys.argv[2]
lines = path.read_text().splitlines()
out = []
replaced = False
for line in lines:
    if line.startswith("SEARXNG_SECRET="):
        out.append(f"SEARXNG_SECRET={secret}")
        replaced = True
    else:
        out.append(line)
if not replaced:
    out.append("")
    out.append(f"SEARXNG_SECRET={secret}")
path.write_text("\n".join(out) + "\n")
PY
	touch "$DEPLOY_DIR/.searxng-secret-rotated"
	chown "$DEPLOY_USER:$DEPLOY_GROUP" "$DEPLOY_DIR/.searxng-secret-rotated"
fi

log "Creating $NGINX_UPSTREAM"
if [[ ! -f "$NGINX_UPSTREAM" ]]; then
	cat >"$NGINX_UPSTREAM" <<'EOF'
# Managed by scripts/deploy-selfhosted.sh - do not edit by hand.
upstream blog_frontend {
    server 127.0.0.1:9009;
    keepalive 32;
}
upstream blog_backend {
    server 127.0.0.1:8088;
    keepalive 32;
}
EOF
fi
chown "$DEPLOY_USER:$DEPLOY_GROUP" "$NGINX_UPSTREAM"
chmod 664 "$NGINX_UPSTREAM"

log "Pointing the blog vhosts at the upstreams"
python3 - "$NGINX_SITE" <<'PY'
import pathlib, sys

path = pathlib.Path(sys.argv[1])
text = path.read_text()
replacements = {
    "proxy_pass http://127.0.0.1:9009;": "proxy_pass http://blog_frontend;",
    "proxy_pass http://127.0.0.1:8088;": "proxy_pass http://blog_backend;",
}
changed = False
for old, new in replacements.items():
    if old in text:
        text = text.replace(old, new)
        changed = True

if changed:
    path.write_text(text)
    print("vhost updated")
elif "proxy_pass http://blog_frontend;" in text and "proxy_pass http://blog_backend;" in text:
    print("vhost already uses upstreams")
else:
    sys.exit(
        "could not find the blog proxy_pass lines in "
        f"{path}; update them to http://blog_frontend / http://blog_backend manually"
    )
PY

log "Granting '$DEPLOY_USER' passwordless nginx reload"
SUDOERS_TMP="$(mktemp)"
trap 'rm -f "$SUDOERS_TMP"' EXIT
cat >"$SUDOERS_TMP" <<EOF
$DEPLOY_USER ALL=(root) NOPASSWD: $NGINX_BIN -t, $NGINX_BIN -s reload
EOF
visudo -cf "$SUDOERS_TMP"
install -m 0440 -o root -g root "$SUDOERS_TMP" /etc/sudoers.d/blog-deploy

log "Validating nginx config"
"$NGINX_BIN" -t
"$NGINX_BIN" -s reload

cat <<EOF

Done. Next steps:
  1. Confirm $DEPLOY_DIR/.env exists and is readable by $DEPLOY_USER.
  2. Confirm the blog vhosts now use proxy_pass http://blog_frontend /
     http://blog_backend (printed above).
  3. Merge to master - CI runs first, then the deploy workflow.
EOF
