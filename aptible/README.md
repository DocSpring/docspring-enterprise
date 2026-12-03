# DocSpring Enterprise on Aptible

Runs DocSpring Enterprise as an [Aptible](https://www.aptible.com) app, with Aptible's managed PostgreSQL and Redis,
and an S3 bucket in your own AWS account for files.

The full guide is in our docs: https://docspring.com/docs/enterprise/deploy/aptible/

This folder is a Dockerfile deploy: Aptible builds an image from `Dockerfile`, which starts from the DocSpring
Enterprise image and adds [supercronic](https://github.com/aptible/supercronic) to run the scheduled tasks (Aptible has
no scheduler). `Procfile` lists the services and `.aptible.yml` migrates the database before each release.

## What you need

- An Aptible account and the [Aptible CLI](https://www.aptible.com/docs/reference/aptible-cli/overview), signed in
  with `aptible login`.
- Your DocSpring license key and Docker Hub credentials, which DocSpring sends you.
- An S3 bucket for files: private, with the CORS rule from
  [the file storage docs](https://docspring.com/docs/enterprise/requirements/#file-storage), and an IAM user with
  access to that bucket only.

## Install

Aptible deploys the root of a git repository, so put this folder in a repository of its own:

```bash
cp -R aptible ~/docspring-aptible && cd ~/docspring-aptible && git init && git add -A && git commit -m 'DocSpring'
```

Create the app and its databases (choose your environment with `--environment`):

```bash
aptible apps:create docspring
aptible db:create docspring-postgres --type postgresql --version 17
aptible db:create docspring-redis --type redis --version 7.0
aptible db:url docspring-postgres     # the DATABASE_URL
aptible db:url docspring-redis        # the REDIS_URL
```

Set its configuration. Generate the secrets once and keep a copy: they encrypt your data.

```bash
aptible config:set --app docspring \
  APTIBLE_PRIVATE_REGISTRY_USERNAME='<Docker Hub username from DocSpring>' \
  APTIBLE_PRIVATE_REGISTRY_PASSWORD='<Docker Hub token from DocSpring>' \
  DOCSPRING_LICENSE='<your license key>' \
  DOCSPRING_DOMAIN_NAME=docspring.example.com \
  DOCSPRING_FORCE_SSL=true \
  DATABASE_URL='<from aptible db:url>' \
  REDIS_URL='<from aptible db:url>' \
  SECRET_KEY_BASE="$(openssl rand -hex 64)" \
  DOCSPRING_SUBMISSION_DATA_ENCRYPTION_KEY="$(openssl rand -hex 32)" \
  DOCSPRING_ADMIN_EMAIL=admin@example.com \
  DOCSPRING_ADMIN_PASSWORD='<a password for the first admin>' \
  DOCSPRING_AWS_UPLOADS_S3_BUCKET='<bucket>' \
  DOCSPRING_AWS_UPLOADS_S3_REGION='<region>' \
  DOCSPRING_AWS_ACCESS_KEY_ID='<access key ID>' \
  DOCSPRING_AWS_ACCESS_KEY_SECRET='<secret access key>' \
  DOCSPRING_DISABLE_EMAILS=true
```

Deploy it, then give `web` an HTTPS endpoint on container port 4001:

```bash
git remote add aptible "$(aptible apps:info docspring | sed -n 's/^Git Remote: //p')"
git push aptible main
aptible endpoints:https:create --app docspring --default-domain web   # or --managed-tls with your own domain
```

Scale the services (memory in MB):

```bash
aptible apps:scale --app docspring --container-count 2 --container-size 2048 web
aptible apps:scale --app docspring --container-count 2 --container-size 4096 worker
aptible apps:scale --app docspring --container-count 1 --container-size 1024 worker_gj
aptible apps:scale --app docspring --container-count 1 --container-size 1024 cron
```

Sign in with `DOCSPRING_ADMIN_EMAIL` and `DOCSPRING_ADMIN_PASSWORD`, and change the password. Then set up email:
[email notifications](https://docspring.com/docs/enterprise/configuration/email-notifications/).

## Upgrade

Read the release's notes at https://docspring.com/enterprise-releases, change the tag in `Dockerfile`'s `FROM`
line, commit and `git push aptible main`. `.aptible.yml` migrates the database before the new containers start.

## Notes

- Aptible doesn't let containers add Linux capabilities, so `run_as_deploy` can't add its firewall rule for the cloud
  metadata address. It logs a warning and carries on. Aptible's own network isolation applies instead.
- `worker_gj` needs a direct database connection: use the database's own URL, not a connection pooler's.
