#!/usr/bin/env bash
#
# One-time server setup for the blog blue/green pipeline. Run as root on
# tangloaddd:
#
#   sudo bash scripts/setup-server.sh
#
# It is idempotent. It does NOT contain or print any secret.

set -euo pipefail

DEPLOY_USER="${DEPLOY_USER:-runner}"
DEPLOY_GROUP="${DEPLOY_GROUP:-$DEPLOY_USER}"
DEPLOY_DIR="${DEPLOY_DIR:-/home/runner/blog-bsospace}"
NGINX_UPSTREAM="${NGINX_UPSTREAM:-/etc/nginx/conf.d/blog-upstream.conf}"
NGINX_SITE="${NGINX_SITE:-/etc/nginx/sites-available/bso-services}"
NGINX_BIN="${NGINX_BIN:-/usr/sbin/nginx}"
LEGACY_DIR="${LEGACY_DIR:-/home/bom/app/bsospace/blog-bsospace}"

log() { printf '\n==> %s\n' "$*"; }

[[ "$(id -u)" -eq 0 ]] || { echo "run this as root" >&2; exit 1; }
id "$DEPLOY_USER" >/dev/null || { echo "user $DEPLOY_USER does not exist" >&2; exit 1; }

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

if [[ -f "$DEPLOY_DIR/.env" ]] && ! grep -q '^SEARXNG_SECRET=' "$DEPLOY_DIR/.env"; then
	log "Generating a strong SEARXNG_SECRET (compose would otherwise default to 'default')"
	printf '\nSEARXNG_SECRET=%s\n' "$(openssl rand -hex 32)" >>"$DEPLOY_DIR/.env"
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
else:
    print("vhost already uses upstreams")
PY

log "Granting '$DEPLOY_USER' passwordless nginx reload"
cat >/etc/sudoers.d/blog-deploy <<EOF
$DEPLOY_USER ALL=(root) NOPASSWD: $NGINX_BIN -t, $NGINX_BIN -s reload
EOF
chmod 440 /etc/sudoers.d/blog-deploy
visudo -cf /etc/sudoers.d/blog-deploy

log "Validating nginx config"
"$NGINX_BIN" -t
"$NGINX_BIN" -s reload

cat <<EOF

Done. Next steps:
  1. Confirm $DEPLOY_DIR/.env exists and is readable by $DEPLOY_USER.
  2. Open a PR and merge to master - the deploy workflow runs on the
     self-hosted runner (label: tangloaddd-runner).
EOF
