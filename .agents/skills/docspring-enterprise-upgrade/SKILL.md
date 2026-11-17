---
name: docspring-enterprise-upgrade
description: Upgrades a DocSpring Enterprise install (the self-hosted DocSpring Docker image) to a new release, on Docker Compose, Kubernetes with Helm, AWS ECS, Convox or Aptible. Covers reading the release notes and their upgrade notes, backing up first, running the release command before the services change, checking the result and going back to the previous release. Use when the user wants to upgrade, update or patch DocSpring Enterprise, move to a new image version or tag, or asks what a release changes for their install. Not for a new install (docspring-enterprise-install) or other day-to-day work (docspring-enterprise-operate).
license: MIT
metadata:
  author: DocSpring
---

# Upgrade DocSpring Enterprise

Each release is an image tag: the first 10 characters of a commit, such as `c648191044`. The releases and their notes
are at https://docspring.com/enterprise-releases. The full guide is https://docspring.com/docs/enterprise/upgrades/.

## Rules

1. **Never print a secret** (the license key, registry credentials, `SECRET_KEY_BASE`, the encryption key,
   passwords). Say whether a setting is set, not its value.
2. **Read the notes of every release between the current version and the target**, not only the target's. Each
   release's **Upgrade notes** section lists what the install must change: a new service, setting or scheduled task.
   Make those changes as part of the upgrade, and tell the user about each one before you do.
3. **Back up the database before the release command runs**, and confirm the backup finished.
4. **The release command runs before any service moves to the new image.** Use the setup's own upgrade path below,
   which does this. Never restart services on the new image first: the new code would run before its migrations.
5. **Ask before upgrading production.** Upgrading a staging install first is worth suggesting when the user has one.

## 1. Find the current and target versions

- The current version is the image tag the install runs: in `convox.yml`, the Helm values (`image.tag`),
  `terraform.tfvars` (`image_tag`), the Compose `.env` or the Aptible `Dockerfile`'s `FROM` line. The `/admin/system`
  page shows the running commit, whose first 10 characters are the version.
- The target is the latest release unless the user names one. Releases can be skipped: the release command runs every
  migration in between.

## 2. Read the notes

Read each release's notes from the current version up to the target. Summarize for the user what changes for their
install (upgrade notes first, then fixes and features that affect them), and list the changes you'll make.

## 3. Back up

- Managed databases (RDS, Cloud SQL, Azure): take a manual snapshot, or check that point-in-time recovery covers now.
- Otherwise: `pg_dump --format=custom --no-owner "$DATABASE_URL" > docspring-<date>.dump`, from somewhere that can
  reach the database. The Compose setup's `update.sh` does this itself.

## 4. Upgrade

| Setup          | Steps                                                                                                    |
| -------------- | -------------------------------------------------------------------------------------------------------- |
| Docker Compose | `./update.sh <version>`: backs up, pulls, runs the release command, restarts (a minute of downtime)      |
| Kubernetes     | Set `image.tag`, then `helm upgrade` with the same chart, values and `--timeout 30m` as the install      |
| AWS ECS        | Set `image_tag`, `terraform apply` (changes nothing running), then the `terraform output deploy_command` |
| Convox         | Change the tag on every `image:` line in `convox.yml`, then `./update.sh`                                |
| Aptible        | Change the `FROM` line's tag in the `Dockerfile`, commit, `git push aptible main`                        |

On Kubernetes, ECS, Convox and Aptible the release command runs first, and if it fails nothing moves: the old release
keeps running. Read its output, fix the cause and run the upgrade again.

Make the changes the upgrade notes asked for in the same step: a new service in the setup's config, a new setting in
the platform's secret store.

## 5. Check

1. `https://<host>/health` returns `200`.
2. `run_as_deploy rake checks:health_check checks:generate_test_submission` passes, run the way the setup runs one-off
   commands (the folder's README).
3. The commit on `/admin/system` starts with the new version.

## Going back

Our migrations keep the previous release working, so going back one release needs no database restore: deploy the
previous tag the same way (`helm rollback`, set `image_tag` back and deploy, `convox releases rollback <release ID>`,
`./update.sh <previous version>`). Going back further than one release means restoring the backup: ask the user to
contact support@docspring.com first. Either way, tell DocSpring what went wrong.
