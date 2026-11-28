# CI/CD and blue/green deployment

This repository is **public**. Treat every workflow file, log line and build
file as world-readable.

## Rules for this repo

- CI (`.github/workflows/ci.yml`) runs on the self-hosted **chichi** runner
  pool (`chichi-0` … `chichi-9`), which is isolated from the production host.
  Deploy still runs on `tangloaddd-runner` because it must touch production.
- Because the repository is public, **every CI job skips fork pull requests**
  (`github.event.pull_request.head.repo.full_name == github.repository`).
  Fork PRs therefore get no CI; a maintainer can push the branch into this
  repository to run it. This prevents untrusted code from executing on a host
  with docker (root-equivalent) access.
- Deploy (`.github/workflows/deploy.yml`) runs **only** on `push` to `master`,
  never on `pull_request`.
- Secrets live on the server in `/home/runner/blog-bsospace/.env`. They are
  never stored in GitHub secrets, git, Docker images or logs.
- `.env*` is gitignored and `.dockerignore`d. `backend/Dockerfile.prod` must
  never `COPY .env`.

## Colours

| colour | frontend | backend | compose services |
| --- | --- | --- | --- |
| blue | `127.0.0.1:9009` | `127.0.0.1:8088` | `frontend`, `backend` |
| green | `127.0.0.1:9010` | `127.0.0.1:8089` | `frontend-green`, `backend-green` |

Nginx selects the live colour from `/etc/nginx/conf.d/blog-upstream.conf`:

```nginx
upstream blog_frontend { server 127.0.0.1:9009; keepalive 32; }
upstream blog_backend  { server 127.0.0.1:8088; keepalive 32; }
```

## Deploy flow

`scripts/deploy-selfhosted.sh`:

1. fetches `master` into `/home/runner/blog-bsospace` (untracked `.env` kept),
2. builds `blog-backend:<sha>` and `blog-frontend:<sha>`,
3. reads the active colour from the nginx upstream file,
4. starts the **inactive** colour and waits for `/health` and `/home`,
5. rewrites the upstream file to the new colour and reloads nginx,
6. stops the previous colour.

If any health check fails, the new colour is stopped and the previous one keeps
serving traffic.

## Dependency and security cadence

- `.github/dependabot.yml` schedules **daily** updates (03:00-03:30 Asia/Bangkok)
  for npm (frontend), Go modules (backend), Dockerfiles and GitHub Actions.
  Minor/patch updates are grouped.
- On github.com, Dependabot's own update jobs run on GitHub-hosted
  infrastructure; `runs-on` cannot be set in `dependabot.yml`. The PRs it opens
  are tested by `.github/workflows/ci.yml`, which runs on the self-hosted runner
  (fork PRs are skipped).
- `.github/workflows/security-scan.yml` runs **daily on the self-hosted runner**
  at 03:00 Asia/Bangkok: `govulncheck` for the backend, `pnpm audit` for the
  frontend, and gitleaks over the working tree and full history.
- `.gitleaks.toml` allowlists the two historical commits that contain an old
  SearXNG `secret_key` literal. SearXNG has been removed from the stack; the
  allowlist is limited to those commits, not the file path.

## One-time server setup

Run once as root on `tangloaddd`:

```bash
sudo bash scripts/setup-server.sh
```

It creates the deploy directory, the nginx upstream file, points the blog
vhosts at `blog_frontend` / `blog_backend`, and grants the runner passwordless
`nginx -t` / `nginx -s reload`. It copies the existing production `.env` from
the legacy checkout when one is not present yet.

Required runner labels: `self-hosted`, `Linux`, `tangloaddd-runner`.

## Rollback

The previous colour is stopped, not deleted, so its containers still hold the
previous image.

0. Take the same deploy lock so a rollback cannot overlap a deploy:

```bash
cd /home/runner/blog-bsospace
exec 9>.deploy.lock
flock -n 9 || { echo "a deploy is running; retry later"; exit 1; }
```

1. Start the colour you are rolling **back to** and verify it:

```bash
# rolling back to blue:
docker start blog-backend-go-app blog-frontend-nextjs-app
curl -fsS http://127.0.0.1:8088/health
curl -fsS http://127.0.0.1:9009/home

# rolling back to green instead:
# docker start blog-backend-go-green blog-frontend-nextjs-green
# curl -fsS http://127.0.0.1:8089/health
# curl -fsS http://127.0.0.1:9010/home
```

2. Only after both checks pass, point nginx at that colour (pick the direction
   explicitly — the sed below is not symmetric):

```bash
# blue:
sudo sed -i 's/127.0.0.1:9010/127.0.0.1:9009/; s/127.0.0.1:8089/127.0.0.1:8088/' \
  /etc/nginx/conf.d/blog-upstream.conf

# green:
# sudo sed -i 's/127.0.0.1:9009/127.0.0.1:9010/; s/127.0.0.1:8088/127.0.0.1:8089/' \
#   /etc/nginx/conf.d/blog-upstream.conf

sudo nginx -t && sudo nginx -s reload

# release the lock
exec 9>&-
```

Alternatively, revert the commit on `master` and let the deploy workflow run
again (it will build the reverted code on the inactive colour).

Before the very first cutover, make sure the legacy `bso-blog-production`
container is gone (`docker rm -f bso-blog-production`) and that nothing is
listening on 9009.

## What the deploy workflow does

The deploy is triggered by a successful **CI** run on `master` (`workflow_run`),
so a commit that fails tests or the build is never deployed. It checks out the
exact tested SHA, builds `<sha>`-tagged images, ensures `db`/`redis` exist and
match the compose file, starts the inactive colour, verifies it directly and
through nginx, then stops the old colour.
