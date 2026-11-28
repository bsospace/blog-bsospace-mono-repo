#!/usr/bin/env bash
#
# Blue/green deploy for blog.bsospace.com and blog-api.bsospace.com.
#
# Layout
#   blue  colour: backend -> 127.0.0.1:8088, frontend -> 127.0.0.1:9009
#   green colour: backend -> 127.0.0.1:8089, frontend -> 127.0.0.1:9010
#
# Nginx reads the active colour from /etc/nginx/conf.d/blog-upstream.conf.
# This script builds images for the new commit, starts the inactive colour,
# health-checks it, switches the upstreams, then stops the old colour.
#
# Prerequisites (one-time, run scripts/setup-server.sh as root):
#   - $NGINX_UPSTREAM_FILE writable by the deploy user
#   - passwordless sudo for `nginx -t` and `nginx -s reload`
#   - $DEPLOY_DIR writable by the deploy user, with a server-side .env
#
# Secrets are never read from git. This repository is public.

set -euo pipefail

DEPLOY_DIR="${DEPLOY_DIR:-/home/runner/blog-bsospace}"
REPO_URL="${REPO_URL:-https://github.com/bsospace/blog-bsospace-mono-repo.git}"
APP_BRANCH="${APP_BRANCH:-master}"
ENV_FILE="${ENV_FILE:-$DEPLOY_DIR/.env}"
NGINX_UPSTREAM_FILE="${NGINX_UPSTREAM_FILE:-/etc/nginx/conf.d/blog-upstream.conf}"
NGINX_BIN="${NGINX_BIN:-/usr/sbin/nginx}"
FORCE_DEPLOY="${FORCE_DEPLOY:-0}"
COMPOSE_PROJECT="${COMPOSE_PROJECT:-blog-bsospace}"

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

# ---------------------------------------------------------------- preconditions
command -v git >/dev/null || die "git is required"
command -v docker >/dev/null || die "docker is required"
command -v curl >/dev/null || die "curl is required"

[[ -d "$DEPLOY_DIR" ]] || die "$DEPLOY_DIR does not exist; run scripts/setup-server.sh first"
[[ -f "$ENV_FILE" ]] || die "$ENV_FILE is missing (server-side secrets); run scripts/setup-server.sh first"
[[ -w "$NGINX_UPSTREAM_FILE" ]] || die "$NGINX_UPSTREAM_FILE is not writable by $(id -un)"
grep -Eq '^upstream[[:space:]]+blog_(frontend|backend)' "$NGINX_UPSTREAM_FILE" \
	|| die "$NGINX_UPSTREAM_FILE does not define blog_frontend/blog_backend"
sudo -n "$NGINX_BIN" -t >/dev/null 2>&1 \
	|| die "passwordless sudo for '$NGINX_BIN -t' is required"

# ------------------------------------------------------------------- sync code
log "Syncing $APP_BRANCH into $DEPLOY_DIR"
if [[ ! -d "$DEPLOY_DIR/.git" ]]; then
	rm -rf "${DEPLOY_DIR:?}/.git"
	git clone --branch "$APP_BRANCH" "$REPO_URL" "$DEPLOY_DIR"
else
	git -C "$DEPLOY_DIR" remote set-url origin "$REPO_URL"
	git -C "$DEPLOY_DIR" fetch --prune origin "$APP_BRANCH"
	# --hard keeps the untracked server-side .env in place.
	git -C "$DEPLOY_DIR" reset --hard "origin/$APP_BRANCH"
fi

cd "$DEPLOY_DIR"
TAG="$(git rev-parse --short HEAD)"
export IMAGE_TAG="$TAG"
log "Building images for $TAG"

compose() {
	docker compose -p "$COMPOSE_PROJECT" -f docker-compose.prod.yml --env-file "$ENV_FILE" "$@"
}

compose build backend frontend

# ---------------------------------------------------------------- active colour
read_port() {
	local name="$1" fallback="$2" port
	port="$(grep -A2 "upstream $name" "$NGINX_UPSTREAM_FILE" 2>/dev/null \
		| grep -oE '127\.0\.0\.1:[0-9]+' | head -n1 | cut -d: -f2 || true)"
	printf '%s' "${port:-$fallback}"
}

FE_ACTIVE="$(read_port blog_frontend 9009)"
BE_ACTIVE="$(read_port blog_backend 8088)"

if [[ "$FE_ACTIVE" == "9009" ]]; then
	NEXT_FE_SERVICE="frontend-green"; NEXT_FE_PORT=9010; OLD_FE_SERVICE="frontend"
else
	NEXT_FE_SERVICE="frontend"; NEXT_FE_PORT=9009; OLD_FE_SERVICE="frontend-green"
fi

if [[ "$BE_ACTIVE" == "8088" ]]; then
	NEXT_BE_SERVICE="backend-green"; NEXT_BE_PORT=8089; OLD_BE_SERVICE="backend"
else
	NEXT_BE_SERVICE="backend"; NEXT_BE_PORT=8088; OLD_BE_SERVICE="backend-green"
fi

log "Active: frontend :$FE_ACTIVE backend :$BE_ACTIVE"
log "Deploying $TAG to $NEXT_FE_SERVICE (:$NEXT_FE_PORT) and $NEXT_BE_SERVICE (:$NEXT_BE_PORT)"

# ------------------------------------------------------------- start new colour
cleanup_on_failure() {
	printf '\n!! Deploy failed; stopping the new colour and keeping the old one live.\n' >&2
	compose stop "$NEXT_BE_SERVICE" "$NEXT_FE_SERVICE" >/dev/null 2>&1 || true
}
trap cleanup_on_failure ERR

compose up -d --no-deps --force-recreate "$NEXT_BE_SERVICE" "$NEXT_FE_SERVICE"

wait_http() {
	local url="$1" label="$2" i
	for i in $(seq 1 60); do
		if curl -fsS -o /dev/null --max-time 3 "$url"; then
			log "$label healthy"
			return 0
		fi
		sleep 2
	done
	printf 'ERROR: %s did not become healthy at %s\n' "$label" "$url" >&2
	return 1
}

wait_http "http://127.0.0.1:${NEXT_BE_PORT}/health" "backend :$NEXT_BE_PORT"
wait_http "http://127.0.0.1:${NEXT_FE_PORT}/home" "frontend :$NEXT_FE_PORT"

# --------------------------------------------------------------- switch nginx
log "Switching nginx upstreams"
cat >"$NGINX_UPSTREAM_FILE" <<EOF
# Managed by scripts/deploy-selfhosted.sh - do not edit by hand.
upstream blog_frontend {
    server 127.0.0.1:${NEXT_FE_PORT};
    keepalive 32;
}
upstream blog_backend {
    server 127.0.0.1:${NEXT_BE_PORT};
    keepalive 32;
}
EOF

sudo -n "$NGINX_BIN" -t
sudo -n "$NGINX_BIN" -s reload
trap - ERR

# --------------------------------------------------------------- stop old colour
log "Stopping previous colour"
compose stop "$OLD_BE_SERVICE" "$OLD_FE_SERVICE" >/dev/null 2>&1 || true

log "Deploy complete: $TAG is live (frontend :$NEXT_FE_PORT, backend :$NEXT_BE_PORT)"
