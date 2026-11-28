// Disabled: production deploys moved to GitHub Actions.
//
// The old pipeline ran `deploy.sh`, which did `docker compose up -d --build`
// for every service with no health gate and no blue/green switch. It raced the
// new deploy workflow, recreated both colours, and the frontend Jenkins job
// bound 0.0.0.0:9009, colliding with the loopback binding.
//
// See docs/DEPLOY.md. Delete this file once the Jenkins job is removed.
error 'Jenkins deploy is disabled; use the GitHub Actions "Deploy production" workflow.'
