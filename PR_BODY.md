## What

Adds a CI pipeline and a blue/green production deploy for the blog stack.

### CI (`.github/workflows/ci.yml`) — public-repo safe
- Runs **only on GitHub-hosted runners**, no secrets, on every PR (including forks).
- Go: `go vet`, `go test`, `go build`, plus a clean-clone production image build (catches missing files like `keys/blogPublicAccess.pem`).
- Frontend: `pnpm install --frozen-lockfile`, `tsc --noEmit`, `next build`.
- Advisory: `govulncheck`, `pnpm audit`, gitleaks.

### Deploy (`.github/workflows/deploy.yml`)
- `push` to `master` only (and manual dispatch), on the self-hosted org runner `tangloaddd-runner`.
- Never runs for `pull_request`, so fork code cannot touch the server.
- Secrets stay on the server in `/home/runner/blog-bsospace/.env`.

### Blue/green

| colour | frontend | backend |
| --- | --- | --- |
| blue | 9009 | 8088 |
| green | 9010 | 8089 |

`scripts/deploy-selfhosted.sh` builds `blog-backend:<sha>` / `blog-frontend:<sha>`, starts the inactive colour, waits for `/health` and `/home`, swaps the `blog_frontend` / `blog_backend` upstreams, reloads nginx, then stops the old colour. A failed health check stops the new colour and leaves the old one serving.

### Security fixes included
- `backend/Dockerfile.prod` no longer `COPY .env` into the image (it was baking production secrets into a public-repo image).
- Postgres and Redis are bound to `127.0.0.1` instead of `0.0.0.0`.
- Backend gains `GET /health` (liveness, used by the deploy gate).
- Frontend runtime runs as the unprivileged `node` user.
- `.dockerignore` added for the backend; the frontend one is tightened.
- Only the **public** key `backend/keys/blogPublicAccess.pem` is tracked (needed for clean-clone builds).

## Before merging

Run the one-time server setup as root on `tangloaddd`:

```bash
sudo bash scripts/setup-server.sh
```

It creates `/etc/nginx/conf.d/blog-upstream.conf`, points the blog vhosts at `blog_frontend` / `blog_backend`, grants the runner passwordless `nginx -t` / `nginx -s reload`, and seeds the deploy dir `.env`.

`docker-compose.prod.yml` in this PR also fixes the frontend port mapping (`9009:3000`) that is currently only present as an uncommitted change on the server.

## Note on the first deploy

The first run builds the new images, starts the green colour on 8089/9010, verifies health, then switches nginx. The Postgres/Redis loopback binding takes effect when those containers are next recreated; do that in a maintenance window:

```bash
cd /home/runner/blog-bsospace && docker compose -p blog-bsospace --env-file .env -f docker-compose.prod.yml up -d db redis
```
