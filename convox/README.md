# DocSpring Enterprise on AWS with Convox

`install.rb` sets up DocSpring Enterprise in your AWS account on a [Convox](https://github.com/convox/convox) rack: an
EKS cluster, RDS PostgreSQL 17, ElastiCache Redis with TLS and a versioned, encrypted S3 bucket, then the DocSpring app.
It uses the [convox_installer](https://github.com/DocSpring/convox_installer) gem. The full guide is
[Install DocSpring on AWS with Convox](https://docspring.com/docs/enterprise/aws-convox/installation/).

| File                 | What it is                                                                                          |
| -------------------- | --------------------------------------------------------------------------------------------------- |
| `install.rb`         | The install script. Run it again to resume; finished steps are skipped.                             |
| `convox.example.yml` | The app's services, scheduled tasks and container settings. `install.rb` copies it to `convox.yml`. |
| `update.sh`          | Deploys `convox.yml`: builds a release, runs the release command with it, then promotes it.         |

## Install

You need Ruby 3.2 or later, the Convox CLI 3.24.10 or later, the AWS CLI v2.9 or later, Terraform 1.6 or later (or
OpenTofu), your DocSpring license key and the Docker registry credentials we email you.

```sh
aws sso login --profile docspring-admin
export AWS_PROFILE=docspring-admin
./install.rb plan    # what it would create, without changing anything
./install.rb         # install (about 35 minutes)
```

The script saves its settings, including generated passwords and the data encryption key, to `.installer_config.json`.
Keep that file out of git and somewhere safe, and copy `data_encryption_key` to a place outside AWS.

For CI or a coding agent, pass every setting and add `--yes --json`; `./install.rb --help` lists them.

## Upgrade

Read the [release notes](https://docspring.com/enterprise-releases), back up the database, change the tag on every
`image:` line in `convox.yml`, then run `./update.sh`.

## Remove

The script prints the steps when it finishes, and
[Uninstall](https://docspring.com/docs/enterprise/aws-convox/uninstall/) lists them.
