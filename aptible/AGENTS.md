# aptible

DocSpring Enterprise as an Aptible Dockerfile deploy. Read the root `AGENTS.md` first, and `README.md` here.

- `Procfile` implements the services in `../reference/deployment.yml`, `.aptible.yml` its release command, and
  `crontab` (run by supercronic, the `cron` service) its three scheduled tasks. `scripts/check_deployments` checks
  them.
- Aptible reads `Procfile` and `.aptible.yml` from the root of the pushed repository, so customers deploy a copy of
  this folder as its own repository.
- Pin supercronic by version and SHA-256 for both architectures. When you bump it, take the digests from the GitHub
  release's assets (`gh release view <tag> --repo aptible/supercronic --json assets`).
- Check a change: `docker build .` (on any architecture), then
  `docker run --rm --entrypoint sh <image> -c 'supercronic -test /etc/docspring-crontab'`.
- We have no Aptible account to test in: say so in a pull request that changes how this deploys.
