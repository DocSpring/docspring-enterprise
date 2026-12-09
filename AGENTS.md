# Agents: DocSpring Enterprise deployment

This repository holds the ready-made setups for running the DocSpring Enterprise Docker image on each platform. You
may be here to change these setups (a DocSpring engineer's agent) or to install or run DocSpring for a customer (the
customer's agent). Both read this file first, then the `AGENTS.md` in the folder they work in.

## The contract

[`reference/deployment.yml`](reference/deployment.yml) is what every deployment runs: the image, three services (`web`,
`worker`, `worker_gj`), the release command run before each release goes live, three scheduled tasks
(`rake timers:hourly`, `timers:daily`, `timers:weekly`), the container's capabilities, health checks, the required
settings and the S3 bucket's CORS rule. Every folder implements all of it. `scripts/check_deployments` fails CI when a
folder drifts. When the contract changes, change every folder in the same pull request.

Things that are easy to get wrong:

- Every command starts with `run_as_deploy`. It runs the command under `tini` as the unprivileged `deploy` user,
  after blocking the cloud metadata address. Without `tini`, the processes Chromium and LibreOffice leave behind stop
  the worker.
- Containers start as root (`run_as_deploy` needs it to switch users). Never set `runAsNonRoot`, a `USER` or a
  different `user:`. Drop every capability except `SETUID`, `SETGID` and `KILL`, plus `NET_ADMIN` where the
  platform allows it (`reference/deployment.yml` says where it doesn't, and what to do instead).
- Run Puma, Sidekiq and GoodJob directly (`run_as_deploy sidekiq`), never under `foreman`: foreman kills its
  processes 5 seconds after a stop signal, so jobs and requests stop part way through.
- The scheduled tasks are three buckets that each image release fills. Never add a scheduled job for a single rake
  task: put it in a bucket in the DocSpring app instead.
- `worker_gj` needs a direct database connection, not a pgbouncer transaction pool.
- `DOCSPRING_SUBMISSION_DATA_ENCRYPTION_KEY` and `SECRET_KEY_BASE` are generated once per install and never change. A
  lost encryption key means the data it encrypted can't be read.
- The image tags are the first 10 characters of a commit (`c648191044`). Pin one; `latest` moves with each release.

## Checks

```bash
scripts/check_deployments            # every folder against reference/deployment.yml
```

To test a running install, `scripts/test_templates <url>` fills a PDF template, an HTML template, a Word template and
a page design through the API and checks each PDF (it reads a live API token from `DOCSPRING_TOKEN_ID` and
`DOCSPRING_TOKEN_SECRET`).

Each folder's `AGENTS.md` lists its own checks (`docker compose config`, `helm lint`, `terraform validate`, ...). CI
runs all of them (`.github/workflows/ci.yml`).

## Installing or running DocSpring for someone

- Use the skills in `.agents/skills/`: `docspring-enterprise-install`, `docspring-enterprise-upgrade` and
  `docspring-enterprise-operate`.
- Never print or log the license key, the registry credentials, `SECRET_KEY_BASE`, the encryption key, database
  passwords or the admin password. Read them into variables; show only whether they're set.
- Ask before anything that deletes data or costs money: creating cloud resources, `terraform destroy`,
  `docker compose down -v`, `helm uninstall`, dropping a database.
- Read the release notes (https://docspring.com/enterprise-releases) before an upgrade, and back up the database
  first. Migrations keep the previous release working, so going back one release needs no restore; further back, the
  backup is the only way to undo a migration.
- The docs at https://docspring.com/docs/enterprise/ are the source of truth for settings and behaviour.

## Conventions

- Plain English in READMEs and comments. Say what a thing does and why, not that it's powerful or easy.
- No customer names, hostnames or secrets anywhere. Example domain: `docspring.example.com`.
- Shell scripts: `set -euo pipefail`, shellcheck clean. Terraform: `terraform fmt`. YAML: two spaces.
- `mise install && lefthook install` sets up the pre-commit hook: it runs `terraform fmt` and stages the result (CI
  has no format check), shellcheck, actionlint and zizmor on the workflows, typos and Betterleaks. CI's `lint` job
  runs the same linters. zizmor fails on an action that isn't pinned to a commit SHA. Exceptions live in
  `_typos.toml` and `.betterleaks.toml`, each with its reason.
