#!/usr/bin/env bash
#
# Blue/green deploy for blog.bsospace.com and blog-api.bsospace.com.
#
# Layout
#   blue  colour: backend -> 127.0.0.1:8088, frontend -> 127.0.0.1:9009
#   green colour: backend -> 127.0.0.1:8089, frontend -> 127.0.0.1:9010
#
# Nginx reads the active colour from /etc/nginx/conf.d/blog-upstream.conf.
# This script builds images for the target commit, starts the inactive colour,
# health-checks it, switches the upstreams, verifies through nginx, then stops
# the old colour.
#
# Prerequisites (one-time, run scripts/setup-server.sh as root):
#   - $NGINX_UPSTREAM_FILE writable by the deploy user
#   - passwordless sudo for `nginx -t` and `nginx -s reload`
#   - $DEPLOY_DIR writable by the deploy user, with a server-side .env
#   - docker network `ollama_net` exists
#
# Secrets are never read from git. This repository is public.

set -Eeuo pipefail

DEPLOY_DIR="${DEPLOY_DIR:-/home/runner/blog-bsospace}"
REPO_URL="${REPO_URL:-https://github.com/bsospace/blog-bsospace-mono-repo.git}"
APP_BRANCH="${APP_BRANCH:-master}"
TARGET_SHA="${TARGET_SHA:-}"
ENV_FILE="${ENV_FILE:-$DEPLOY_DIR/.env}"
NGINX_UPSTREAM_FILE="${NGINX_UPSTREAM_FILE:-/etc/nginx/conf.d/blog-upstream.conf}"
NGINX_BIN="${NGINX_BIN:-/usr/sbin/nginx}"
COMPOSE_PROJECT="${COMPOSE_PROJECT:-blog-bsospace}"
ALLOW_DIRTY="${ALLOW_DIRTY:-0}"

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

compose() {
	docker compose -p "$COMPOSE_PROJECT" -f "$DEPLOY_DIR/docker-compose.prod.yml" \
		--env-file "$ENV_FILE" "$@"
}

# ---------------------------------------------------------------- preconditions
command -v git >/dev/null || die "git is required"
command -v docker >/dev/null || die "docker is required"
command -v curl >/dev/null || die "curl is required"

[[ -d "$DEPLOY_DIR" ]] || die "$DEPLOY_DIR does not exist; run scripts/setup-server.sh first"
[[ -f "$ENV_FILE" ]] || die "$ENV_FILE is missing (server-side secrets); run scripts/setup-server.sh first"
[[ -f "$NGINX_UPSTREAM_FILE" ]] || die "$NGINX_UPSTREAM_FILE does not exist; run scripts/setup-server.sh first"
[[ -w "$NGINX_UPSTREAM_FILE" ]] || die "$NGINX_UPSTREAM_FILE is not writable by $(id -un)"
grep -Eq '^upstream[[:space:]]+blog_(frontend|backend)' "$NGINX_UPSTREAM_FILE" \
	|| die "$NGINX_UPSTREAM_FILE does not define blog_frontend/blog_backend"
sudo -n "$NGINX_BIN" -t >/dev/null 2>&1 \
	|| die "passwordless sudo for '$NGINX_BIN -t' is required"
docker network inspect ollama_net >/dev/null 2>&1 \
	|| die "docker network 'ollama_net' is missing (create it before deploying)"

# One deploy at a time, even if someone runs the script by hand while the
# workflow is running. Keep the lock in the deploy dir, not world-writable /tmp.
if command -v flock >/dev/null 2>&1; then
	exec 9>"$DEPLOY_DIR/.deploy.lock"
	flock -n 9 || die "another deploy is already running"
fi

# Keep a copy of the live upstream config so a failure after the rewrite can
# always put Nginx back on the old colour.
UPSTREAM_BACKUP="$(mktemp "${TMPDIR:-/tmp}/blog-upstream.XXXXXX")"
cp -- "$NGINX_UPSTREAM_FILE" "$UPSTREAM_BACKUP"
SWITCHED=0
NEXT_BE_SERVICE=""
NEXT_FE_SERVICE=""

restore_upstream() {
	cmp -s -- "$UPSTREAM_BACKUP" "$NGINX_UPSTREAM_FILE" && return 0
	cp -- "$UPSTREAM_BACKUP" "$NGINX_UPSTREAM_FILE"
	if ! sudo -n "$NGINX_BIN" -t >/dev/null 2>&1; then
		printf 'ERROR: restored upstream file failed nginx -t\n' >&2
		return 1
	fi
	if ! sudo -n "$NGINX_BIN" -s reload >/dev/null 2>&1; then
		printf 'ERROR: nginx reload of the restored upstream failed\n' >&2
		return 1
	fi
	return 0
}

cleanup_on_exit() {
	local rc=$?
	trap - EXIT
	if (( rc != 0 )); then
		printf '\n!! Deploy failed (exit %s).\n' "$rc" >&2
		local stop_candidate=1
		if (( SWITCHED == 1 )); then
			# The new colour is verified and live; never stop it on a later error.
			stop_candidate=0
		elif ! restore_upstream; then
			printf '!! Could not confirm nginx rollback; keeping the new colour running.\n' >&2
			stop_candidate=0
		fi
		if (( stop_candidate == 1 )) && [[ -n "$NEXT_BE_SERVICE" && -n "$NEXT_FE_SERVICE" ]]; then
			compose stop "$NEXT_BE_SERVICE" "$NEXT_FE_SERVICE" >/dev/null 2>&1 || true
		fi
	fi
	rm -f -- "$UPSTREAM_BACKUP"
	exit "$rc"
}
trap cleanup_on_exit EXIT

# ------------------------------------------------------------------- sync code
if [[ -n "$TARGET_SHA" ]]; then
	log "Syncing $TARGET_SHA into $DEPLOY_DIR"
else
	log "Syncing $APP_BRANCH into $DEPLOY_DIR"
fi

if [[ ! -d "$DEPLOY_DIR/.git" ]]; then
	# Never re-clone: DEPLOY_DIR already holds the untracked server-side .env,
	# and `git clone` refuses to write into a non-empty directory.
	log "Initialising a git checkout in the existing directory"
	git -C "$DEPLOY_DIR" init -q
fi
if git -C "$DEPLOY_DIR" remote get-url origin >/dev/null 2>&1; then
	git -C "$DEPLOY_DIR" remote set-url origin "$REPO_URL"
else
	git -C "$DEPLOY_DIR" remote add origin "$REPO_URL"
fi

# Refuse to silently discard server-side edits to tracked files.
if git -C "$DEPLOY_DIR" rev-parse --verify HEAD >/dev/null 2>&1; then
	if [[ "$ALLOW_DIRTY" != "1" ]] && ! git -C "$DEPLOY_DIR" diff --quiet HEAD -- .; then
		die "$DEPLOY_DIR has local changes to tracked files; commit them or set ALLOW_DIRTY=1"
	fi
fi

if [[ -n "$TARGET_SHA" ]]; then
	git -C "$DEPLOY_DIR" fetch --prune --tags origin "$TARGET_SHA"
	git -C "$DEPLOY_DIR" reset --hard "$TARGET_SHA"
else
	git -C "$DEPLOY_DIR" fetch --prune --tags origin "$APP_BRANCH"
	# --hard updates tracked files only; the untracked .env is preserved.
	git -C "$DEPLOY_DIR" reset --hard "origin/$APP_BRANCH"
fi

TAG="$(git -C "$DEPLOY_DIR" rev-parse --short HEAD)"
export IMAGE_TAG="$TAG"

# Real build identity for the footer, baked into the frontend bundle.
if [[ -z "${NEXT_PUBLIC_APP_VERSION:-}" ]]; then
	NEXT_PUBLIC_APP_VERSION="$(git -C "$DEPLOY_DIR" describe --tags --always 2>/dev/null \
		|| git -C "$DEPLOY_DIR" rev-parse --short HEAD)"
fi
if [[ -z "${NEXT_PUBLIC_BUILD_TIME:-}" ]]; then
	NEXT_PUBLIC_BUILD_TIME="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
fi
export NEXT_PUBLIC_APP_VERSION NEXT_PUBLIC_BUILD_TIME
log "Build version $NEXT_PUBLIC_APP_VERSION at $NEXT_PUBLIC_BUILD_TIME"

LAST_DEPLOYED_FILE="$DEPLOY_DIR/.last-deployed"
if [[ -f "$LAST_DEPLOYED_FILE" ]]; then
	LAST_SHA="$(cat "$LAST_DEPLOYED_FILE")"
	if git -C "$DEPLOY_DIR" cat-file -e "${LAST_SHA}^{commit}" 2>/dev/null; then
		CHANGED="$(git -C "$DEPLOY_DIR" diff --name-only "$LAST_SHA" "$TAG" -- || true)"
		if ! grep -Eq '^(backend/|frontend/|docker-compose[^/]*\.yml$|scripts/)' <<<"$CHANGED"; then
			log "No app changes between ${LAST_SHA:0:7} and $TAG; skipping deploy"
			printf '%s\n' "$TAG" >"$LAST_DEPLOYED_FILE"
			exit 0
		fi
	fi
fi

# Fail before the build if the compose file (and the server .env interpolation)
# is invalid. --quiet keeps interpolated values out of the log.
compose config --quiet

# Make sure the data services exist and that any compose-level change (for
# example the loopback port binding) is applied. No-op when already current.
log "Ensuring db/redis"
# --remove-orphans cleans up services removed from this file (searxng, caddy,
# the legacy pgadmin) without touching the blue/green services.
compose up -d --remove-orphans db redis

log "Building images for $TAG"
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

case "$FE_ACTIVE:$BE_ACTIVE" in
9009:8088)
	NEXT_FE_SERVICE="frontend-green"; NEXT_FE_PORT=9010; OLD_FE_SERVICE="frontend"
	NEXT_BE_SERVICE="backend-green"; NEXT_BE_PORT=8089; OLD_BE_SERVICE="backend"
	;;
9010:8089)
	NEXT_FE_SERVICE="frontend"; NEXT_FE_PORT=9009; OLD_FE_SERVICE="frontend-green"
	NEXT_BE_SERVICE="backend"; NEXT_BE_PORT=8088; OLD_BE_SERVICE="backend-green"
	;;
*)
	die "unexpected active colour in $NGINX_UPSTREAM_FILE (frontend :$FE_ACTIVE, backend :$BE_ACTIVE)"
	;;
esac

log "Active: frontend :$FE_ACTIVE backend :$BE_ACTIVE"
log "Deploying $TAG to $NEXT_FE_SERVICE (:$NEXT_FE_PORT) and $NEXT_BE_SERVICE (:$NEXT_BE_PORT)"

# ------------------------------------------------------------- start new colour
compose up -d --no-deps --force-recreate "$NEXT_BE_SERVICE" "$NEXT_FE_SERVICE"

wait_http() {
	local url="$1" label="$2" i
	for i in $(seq 1 90); do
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

# If nginx rejects the new file, exit now: the EXIT trap restores the previous
# upstreams before the old colour is touched.
sudo -n "$NGINX_BIN" -t
sudo -n "$NGINX_BIN" -s reload

# Verify through nginx itself (SNI + Host) before stopping the old colour, so a
# vhost that was never pointed at the upstreams cannot cause a silent outage.
# `nginx -s reload` returns before the old workers finish in-flight requests.
# Retry briefly so a request served by a draining worker (the previous colour,
# which may not have the new /health route yet) cannot fail the deploy.
verify_via_nginx() {
	local host="$1" path="$2" i
	for i in $(seq 1 20); do
		if curl -fsS -o /dev/null --max-time 5 \
			--resolve "${host}:443:127.0.0.1" "https://${host}${path}"; then
			return 0
		fi
		sleep 1
	done
	return 1
}

log "Verifying through nginx"
if ! verify_via_nginx blog-api.bsospace.com /health; then
	restore_upstream
	die "nginx still returns a bad response for blog-api.bsospace.com after the switch"
fi
if ! verify_via_nginx blog.bsospace.com /home; then
	restore_upstream
	die "nginx still returns a bad response for blog.bsospace.com after the switch"
fi

SWITCHED=1

# --------------------------------------------------------------- stop old colour
log "Stopping previous colour"
compose stop "$OLD_BE_SERVICE" "$OLD_FE_SERVICE" >/dev/null 2>&1 || true

printf '%s\n' "$TAG" >"$LAST_DEPLOYED_FILE"
log "Deploy complete: $TAG is live (frontend :$NEXT_FE_PORT, backend :$NEXT_BE_PORT)"
