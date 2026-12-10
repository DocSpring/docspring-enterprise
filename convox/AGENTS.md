# convox

The Convox install: `install.rb` (a script on the `convox_installer` gem, 4.x), `convox.example.yml` (copied to
`convox.yml` on install) and `update.sh` (build, release command, promote). README.md is for customers.

## Validate

Static checks only. Never run `install.rb` (not even `plan`) against an AWS account, and use no AWS credentials.

```sh
cd convox
ruby -c install.rb
shellcheck update.sh
ruby -ryaml -e 'YAML.load_file("convox.example.yml")'
../scripts/check_deployments
```

To try the script with an unreleased gem, point `CONVOX_INSTALLER_PATH` at a checkout of the gem.

## Invariants

- Keep in step with `../reference/deployment.yml`: each service's `command`, the `timers`, the securityContext
  (Convox 3.24.10 or later), `web`'s `timeout` and `termination.grace`, the health check path, and the release
  command in both `install.rb` and `update.sh`.
- New code never runs before its migrations: `install.rb` and `update.sh` run the release command with a built
  release, then promote it. Never use plain `convox deploy` in either.
- `install.rb` sets `DOCSPRING_DOMAIN_NAME` and `DOCSPRING_DISABLE_EMAILS` only when they're missing, so running it
  again doesn't undo a custom domain or an email setup. Every other value it sets comes from Terraform or the settings
  file and doesn't change.
- Never let anything regenerate `secret_key_base` or `data_encryption_key` in an existing `.installer_config.json`.
- `install.rb` never prints a secret. The gem masks known secrets in its output; tell people where a value is saved
  instead of printing it.
- Use the `DOCSPRING_` names for settings (the docs' environment variables page), not their older aliases.
- Every service in `convox.example.yml` sets `DOCSPRING_FORCE_SSL=true`, `command` included: it runs the release
  command and the timers, which build links (emails, the OAuth issuer) and would make them `http`.
- `install.rb`'s default node type (t3.large) must fit a `worker` (3 GB) beside the rack's own pods. A t3.medium can't,
  and the rack can't add a node that would fit one (test install, 10 Dec 2026).
