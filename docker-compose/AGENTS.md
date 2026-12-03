# docker-compose

DocSpring Enterprise on one server. Read the root `AGENTS.md` first, and `README.md` here for the install steps.

## Changing these files

- `compose.yaml` implements `../reference/deployment.yml`: the service names, commands, release command,
  capabilities and health checks must match it. `scripts/check_deployments` (CI) checks.
- The image tag variable is `IMAGE_TAG`, not `DOCSPRING_*`: `env_file` passes every `.env` variable into the
  containers, and the app warns about `DOCSPRING_` names it doesn't know.
- `release` is the only service that may add `CHOWN`: it gives the new `uploads` volume to the `deploy` user.
- The scheduled tasks come from the host's cron (`install-schedule.sh`), not a container with the Docker socket.
- Check your change: `docker compose config --quiet` (with a `.env` made by `./setup.sh`), `shellcheck *.sh`.
- Test it for real with `docker compose up -d --wait`, then
  `docker compose run --rm tasks run_as_deploy rake checks:health_check checks:generate_test_submission`
  (needs a valid license), then `./backup.sh`, then `docker compose down -v`.

## Running an install for someone

- Never print `.env`: it holds the license, the secrets and the admin password. Read single settings with
  `grep '^NAME=' .env | cut -d= -f2-` into a variable when you must.
- Never run `./setup.sh` over an existing `.env` (it refuses) or delete the `postgres` volume without a backup:
  `docker compose down -v` deletes the database.
- Upgrades: `./update.sh <version>`, after reading that release's notes. Rollback means restoring the backup it made,
  because migrations only go forward.
