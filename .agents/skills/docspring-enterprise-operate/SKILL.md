---
name: docspring-enterprise-operate
description: Runs a DocSpring Enterprise install (the self-hosted DocSpring Docker image) day to day, on Docker Compose, Kubernetes, AWS ECS, Convox or Aptible. Covers changing settings, one-off commands and the Rails console, logs, the scheduled tasks, health checks, admin users and locked-out admins, backups, scaling, and diagnosing common problems (the license check, failed PDFs, stuck jobs, uploads, emails, timeouts). Use when the user asks to configure, troubleshoot, debug, scale, back up or check on their DocSpring Enterprise install, or to run a command or rake task on it. Not for a new install (docspring-enterprise-install) or an upgrade (docspring-enterprise-upgrade).
license: MIT
metadata:
  author: DocSpring
---

# Run DocSpring Enterprise

An install runs three services from one image: `web` (Puma, port 4001), `worker` (Sidekiq: PDFs, emails, webhooks)
and `worker_gj` (GoodJob: account exports and imports), plus three scheduled tasks. The settings are environment
variables, listed at https://docspring.com/docs/enterprise/configuration/environment-variables/.

## Rules

1. **Never print a secret.** Don't run `env`, `printenv`, `convox env`, `kubectl get secret -o yaml`,
   `aptible config` or `docker compose config` where the output reaches the conversation: filter to the names you
   need (`convox env | cut -d= -f1`), or check whether one is set.
2. **Never look at customer documents or submission data.** Diagnose with IDs, counts, statuses, error messages and
   logs. If a problem needs a document's contents, ask the user to look.
3. **Ask before anything that changes or deletes data**: rake tasks that write, Rails console changes, restarts in
   production, scaling down, deleting jobs or records. Reading logs and statuses needs no approval.
4. **Never change `DOCSPRING_SUBMISSION_DATA_ENCRYPTION_KEY` or `SECRET_KEY_BASE`** on a running install. A new
   encryption key makes the stored data unreadable.
5. **Start every command with `run_as_deploy`**, as the services do.

## Running commands

Run one-off commands with the same image and settings as the services:

| Setup          | One-off command                                                                        | Logs                                       |
| -------------- | -------------------------------------------------------------------------------------- | ------------------------------------------ |
| Docker Compose | `docker compose run --rm tasks run_as_deploy <command>`                                | `docker compose logs -f web worker`        |
| Kubernetes     | `kubectl exec -n docspring deploy/docspring-enterprise-web -- run_as_deploy <command>` | `kubectl logs -n docspring deploy/...`     |
| AWS ECS        | `terraform output run_task_command` (a task that runs and exits), or ECS Exec          | CloudWatch (`terraform output log_groups`) |
| Convox         | `convox run command '<command>'`                                                       | `convox logs`                              |
| Aptible        | `aptible ssh --app docspring <command>`                                                | `aptible logs --app docspring`             |

A Rails console is `run_as_deploy rails console` (add `-it` for `kubectl exec`).

## Changing settings

Set the variable where the setup keeps it (`.env`, the Helm values or Secret, `extra_environment` or `extra_secrets`
in Terraform, `convox env set`, `aptible config:set`), then restart the services so they read it: `docker compose up -d`,
`kubectl rollout restart deployment -n docspring -l app.kubernetes.io/instance=docspring-enterprise`, the ECS deploy
command, `./update.sh` on Convox (Aptible restarts by itself). The `/admin/system` page shows the values the app sees,
with secrets hidden.

## Checks

- `/health/site`: the app has booted. `/health`: the database, Redis and the cache work too.
- `run_as_deploy rake checks:health_check`: PostgreSQL, Redis, file storage and Sidekiq. Add
  `checks:generate_test_submission` to make a test PDF from start to finish.
- `/sidekiq` (Owners and Developers) shows Sidekiq's queues, retries and dead jobs, and `/good_job` GoodJob's.

## Scheduled tasks

Three tasks run every scheduled job the install needs: `rake timers:hourly` (`15 * * * *`), `timers:daily`
(`0 3 * * *`) and `timers:weekly` (`0 4 * * 0`). Run one now with the one-off command, or one step of it with `ONLY`:
`run_as_deploy rake timers:daily ONLY=submissions:expire_overdue_submissions`. Details:
https://docspring.com/docs/enterprise/scheduled-tasks/.

## Admin users

- Admins have the Owner, Developer or Support role (https://docspring.com/docs/enterprise/admin-users/).
- Everyone locked out: run `run_as_deploy rake db:seed` as a one-off command with `DOCSPRING_ADMIN_EMAIL` and
  `DOCSPRING_ADMIN_PASSWORD` set to a new admin's. It creates that user as an Owner, and does nothing if the email
  address already exists. Ask the user for the password, or have them set it themselves; never choose one they can't
  see.

## Common problems

| Symptom                                                           | Look at                                                                                                                                                                                                                                                 |
| ----------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Submissions fail with "Your DocSpring license is no longer valid" | The install can't reach `https://api.docspring.com` (it's disabled 30 days after its last passing check; the admin pages show a banner first), or the license was revoked. Check outbound HTTPS from the containers, then contact support@docspring.com |
| PDFs stay pending                                                 | Is `worker` running and healthy? Sidekiq's queues and retries; the worker's logs                                                                                                                                                                        |
| Account exports or imports stay queued                            | Is `worker_gj` running? It needs a direct database connection, not a pgbouncer transaction pool                                                                                                                                                         |
| Uploads fail in the browser                                       | The bucket's CORS rule allows the install's origin (https://docspring.com/docs/enterprise/requirements/)                                                                                                                                                |
| Large uploads or long requests fail at a proxy                    | The proxy or load balancer allows 110 MB bodies and a 240-second timeout                                                                                                                                                                                |
| No emails                                                         | `DOCSPRING_DISABLE_EMAILS` is off and an email provider is set; the worker's logs                                                                                                                                                                       |
| Containers restart on every deploy or stop part way               | The container settings match the setup's (`run_as_deploy`, capabilities, no foreman)                                                                                                                                                                    |
| A scheduled task didn't run                                       | The platform's schedule points at the current image; run the task by hand and read its output                                                                                                                                                           |

If you can't find the cause, collect the error messages, the image version and what changed recently, and have the
user send them to support@docspring.com.

## Backups and scaling

- Back up the database (managed snapshots or point-in-time recovery, or `pg_dump`) and the bucket (versioning), and
  keep the encryption key and `SECRET_KEY_BASE` somewhere separate. Back up Redis with them: it holds the job queues,
  and a database restored without them has submissions that stay pending. Stop `worker` (Sidekiq) while you back up
  the database and Redis, so a job can't finish between the two, then start it again. Docker Compose's `backup.sh`
  does all of that, and `docker-compose/README.md` restores it.
- `web` and `worker` scale out to any number of containers; one `worker_gj` is enough. Sizes are at
  https://docspring.com/docs/enterprise/requirements/#cpu-and-memory.
