# DocSpring Enterprise with Docker Compose

Runs DocSpring Enterprise on one Linux server: the app's web server and workers, PostgreSQL, Valkey (Redis) and
Caddy, which gets a free HTTPS certificate from Let's Encrypt. Good for a trial, or for a production install that one
server can handle. For high availability, use the [Kubernetes chart](../kubernetes) or [AWS ECS](../aws-ecs).

The full guide is in our docs: https://docspring.com/docs/enterprise/deploy/docker-compose/

## What you need

- A Linux server with Docker Engine 24 or later and the Compose plugin, amd64 or arm64, with at least 4 CPUs, 8 GB of
  memory and 50 GB of disk. (Docker Desktop on a Mac works for a trial.)
- A DNS name pointing at the server, with ports 80 and 443 open, unless your own proxy handles HTTPS.
- Your DocSpring license key and Docker Hub credentials, which DocSpring sends you.
- Outbound HTTPS to `api.docspring.com` for the license check.

## Install

```bash
git clone https://github.com/DocSpring/docspring-enterprise.git
cd docspring-enterprise/docker-compose
./setup.sh                      # writes .env with new secrets
$EDITOR .env                    # license, domain, admin email, email and file storage settings
docker login -u <username>      # with the token DocSpring sent you
docker compose up -d --wait     # migrates the database, creates the admin user, starts everything
sudo ./install-schedule.sh      # the hourly, daily and weekly tasks, from the host's cron
```

Then go to `https://<your domain>` and sign in with `DOCSPRING_ADMIN_EMAIL` and `DOCSPRING_ADMIN_PASSWORD` from
`.env`. Change the password once you're in.

## What runs

| Service     | What it does                                                                                       |
| ----------- | -------------------------------------------------------------------------------------------------- |
| `release`   | Runs before the others on each `docker compose up`: creates or migrates the database, then exits   |
| `web`       | The app and the API, on port 4001                                                                  |
| `worker`    | Sidekiq: generates PDFs, runs Chromium, LibreOffice and the PDF tools, sends email and webhooks    |
| `worker_gj` | GoodJob: account exports and imports                                                               |
| `postgres`  | PostgreSQL 17, in the `postgres` volume                                                            |
| `redis`     | Valkey 8, in the `redis` volume                                                                    |
| `caddy`     | HTTPS for `DOCSPRING_DOMAIN_NAME` (the `caddy` profile)                                            |
| `tasks`     | Not a running service: `docker compose run --rm tasks run_as_deploy rake ...` runs one-off commands |

The app's containers start as root only to block the cloud metadata address and switch to the `deploy` user. They
drop every Linux capability except the four that needs.

## Your own proxy or load balancer

Set `COMPOSE_PROFILES=` (empty) in `.env` to leave Caddy out, and publish web's port in a `compose.override.yaml`:

```yaml
services:
  web:
    ports: ['127.0.0.1:4001:4001']
```

Your proxy must send `X-Forwarded-Proto: https`, allow request bodies of at least 110 MB, and wait at least 240
seconds for a response.

## File storage

Without a bucket, template files and generated PDFs are kept in the `uploads` volume. For production we recommend an
S3 bucket: it's backed up and versioned by AWS, and the server keeps no files. Create a private bucket, give it this
CORS rule (browsers upload template files straight to it), then set `DOCSPRING_AWS_UPLOADS_S3_BUCKET`,
`DOCSPRING_AWS_UPLOADS_S3_REGION` and an access key in `.env`:

```json
[
  {
    "AllowedMethods": ["GET", "PUT", "POST"],
    "AllowedHeaders": ["Authorization", "cache-control", "x-requested-with", "content-type"],
    "AllowedOrigins": ["https://docspring.example.com"],
    "MaxAgeSeconds": 3000
  }
]
```

## Upgrade

Read the release's notes at https://docspring.com/enterprise-releases, then:

```bash
./update.sh <version>
```

It backs up the database, pulls the new image, migrates the database and restarts the services. The site is down for
the minute or so the restart takes.

## Back up

`./backup.sh` writes a database dump, a copy of Redis (the job queues) and, without a bucket, the uploads volume to
`./backups`, and keeps the last 14 of each. It stops the `worker` service while it copies them, so the copies match,
and starts it again after; the site stays up. Run it from cron and copy `./backups` off the server. Keep a copy of `.env`
somewhere safe too: without `DOCSPRING_SUBMISSION_DATA_ENCRYPTION_KEY`, the encrypted data in a backup can't be read.

## Restore

Restore the files from one backup, with the same `.env`. `<time>` is the backup's timestamp, such as
`20261201T030000Z`.

```bash
docker compose stop web worker worker_gj

# The database
docker compose exec -T postgres pg_restore -U docspring -d docspring --clean --if-exists < backups/docspring-<time>.dump

# The uploads volume (only if you have an uploads-<time>.tar.gz)
docker compose run --rm --no-deps --user deploy --entrypoint tar -v "$(pwd)/backups:/backups:ro" release \
  -xzf /backups/uploads-<time>.tar.gz -C /app/public

# Redis. Its append-only file would replace a copied-in dump, so this loads the copy with the file turned off, then
# writes a new one from it.
docker compose stop redis
docker compose run --rm --no-deps -v "$(pwd)/backups:/backups:ro" --entrypoint sh redis -c '
  set -e
  rm -rf /data/appendonlydir
  cp /backups/redis-<time>.rdb /data/dump.rdb
  valkey-server --appendonly no --daemonize yes
  until valkey-cli ping >/dev/null 2>&1; do sleep 1; done
  valkey-cli config set appendonly yes >/dev/null
  sleep 1
  until valkey-cli info persistence | grep -q aof_rewrite_in_progress:0 &&
    valkey-cli info persistence | grep -q aof_rewrite_scheduled:0; do sleep 1; done
  valkey-cli shutdown || true'

docker compose up -d
```

Submissions that were waiting for their PDFs when the backup ran are processed once the workers start.

## Commands

```bash
docker compose ps                                                   # what's running
docker compose logs -f web worker                                   # logs
docker compose run --rm tasks run_as_deploy rails console           # a Rails console
docker compose run --rm tasks run_as_deploy rake checks:health_check checks:generate_test_submission
docker compose run --rm tasks run_as_deploy rake timers:daily       # run the daily tasks now
```
