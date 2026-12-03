# DocSpring Enterprise deployment

Configuration and scripts for running [DocSpring Enterprise](https://docspring.com/docs/enterprise/) on your own
infrastructure. DocSpring Enterprise is one Docker image, for both amd64 and arm64, that runs anywhere you can run
containers with PostgreSQL, Redis and file storage. Each folder here is a ready-made setup for one platform:

| Folder                               | Platform                                      | Good for                                                         |
| ------------------------------------ | --------------------------------------------- | ---------------------------------------------------------------- |
| [`docker-compose/`](docker-compose/) | Docker Compose on one Linux server            | Trials, and production installs that one server can handle       |
| [`kubernetes/`](kubernetes/)         | A Helm chart for any Kubernetes cluster       | Teams that already run Kubernetes (EKS, GKE, AKS, on-premises)   |
| [`aws-ecs/`](aws-ecs/)               | Terraform for AWS ECS on Fargate              | AWS accounts without Kubernetes: no servers to manage            |
| [`convox/`](convox/)                 | An install script for AWS with Convox         | A complete AWS setup (EKS, RDS, ElastiCache, S3) from one script |
| [`aptible/`](aptible/)               | Aptible                                       | Teams on Aptible's compliance-focused platform                   |

Another platform (Nomad, Render, Fly.io, OpenShift, plain `docker run` with systemd) works too: run the services,
release command and scheduled tasks that [`reference/deployment.yml`](reference/deployment.yml) describes.

## Docs

The full guides are in our docs: https://docspring.com/docs/enterprise/

- [Choosing a deployment](https://docspring.com/docs/enterprise/)
- [Requirements](https://docspring.com/docs/enterprise/requirements/)
- [The Docker image](https://docspring.com/docs/enterprise/docker-image/): registries, tags, amd64 and arm64
- [Services](https://docspring.com/docs/enterprise/services/) and
  [scheduled tasks](https://docspring.com/docs/enterprise/scheduled-tasks/)
- [Upgrades](https://docspring.com/docs/enterprise/upgrades/)
- [Environment variables](https://docspring.com/docs/enterprise/configuration/environment-variables/)
- [Releases and their notes](https://docspring.com/enterprise-releases)

## Before you start

You'll need your DocSpring license key and the credentials for DocSpring's Docker registry. We send both by email
when you sign up for DocSpring Enterprise. Contact [enterprise@docspring.com](mailto:enterprise@docspring.com) if you
don't have them.

## AI agents

Each folder has an `AGENTS.md` for coding agents, and [`.agents/skills/`](.agents/skills/) has skills for installing,
upgrading and running DocSpring Enterprise. Start with [`AGENTS.md`](AGENTS.md).

## Support

Email [support@docspring.com](mailto:support@docspring.com). Issues and pull requests for these configs are welcome.

## License

The files in this repository are MIT licensed (see [LICENSE](LICENSE)). The DocSpring Enterprise image they run is
proprietary software that needs a DocSpring license.
