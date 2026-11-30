# DocSpring Enterprise on Kubernetes

A Helm chart that runs DocSpring Enterprise on your own Kubernetes cluster: Amazon EKS, Google GKE, Azure AKS or any
other conformant cluster.

The chart runs the DocSpring Enterprise image (`docspringcom/docspring-enterprise`, for linux/amd64 and linux/arm64)
as:

| What                           | Kubernetes object                    | Runs                                         |
| ------------------------------ | ------------------------------------ | -------------------------------------------- |
| `web`: the web server (Puma)   | Deployment, Service, optional HPA    | `run_as_deploy puma -C config/puma.rb` |
| `worker`: Sidekiq              | Deployment, optional HPA             | `run_as_deploy sidekiq`                   |
| `worker_gj`: GoodJob           | Deployment                           | `run_as_deploy good_job`                  |
| The release command            | Helm hook Job (pre-install, upgrade) | `run_as_deploy rake db:prepare`              |
| Hourly, daily and weekly tasks | Three CronJobs                       | `run_as_deploy rake timers:<bucket>`         |

It also creates a ConfigMap and a Secret for the settings, a ServiceAccount, PodDisruptionBudgets, and optionally an
Ingress, a Gateway API HTTPRoute and NetworkPolicies.

It doesn't run PostgreSQL, Redis or file storage. Use managed services (RDS, Cloud SQL, Azure Database for
PostgreSQL; ElastiCache, Memorystore, Azure Cache for Redis; S3 or Google Cloud Storage) or run them yourself (see
[PostgreSQL and Redis for a trial](#postgresql-and-redis-for-a-trial)).

The full documentation for DocSpring Enterprise is at https://docspring.com/docs/enterprise/, and every setting is
listed at https://docspring.com/docs/enterprise/configuration/environment-variables/.

## Requirements

- Kubernetes 1.27 or later, and Helm 3.8 or later (for OCI charts; Helm 4 works too).
- Nodes that can run the containers' security settings. Each container starts as root with only the `SETUID`,
  `SETGID`, `KILL` and `NET_ADMIN` capabilities, adds a firewall rule that blocks the cloud metadata address
  (169.254.169.254), and runs DocSpring as the unprivileged `deploy` user. `NET_ADMIN` needs:
  - The namespace's Pod Security Admission level to be `privileged`. The `baseline` and `restricted` levels reject
    it. (Nothing else in the pods is privileged: no privileged containers, no host namespaces, no privilege
    escalation.)
  - EC2 nodes on EKS (managed node groups or Karpenter): AWS Fargate doesn't allow it.
  - The `allow-net-admin` workload policy on GKE Autopilot.

  Where you can't allow `NET_ADMIN`, set `metadataFirewall: false` and `networkPolicy.enabled: true`: the
  NetworkPolicy blocks the metadata address instead (your cluster's network plugin must enforce NetworkPolicies).
  The namespace can then use the `baseline` level.
- PostgreSQL 14 or later (17 recommended) and Redis 6.2 or later, reachable from the cluster.
- An S3 bucket (any region) or a Google Cloud Storage bucket. On Kubernetes, files must go to a bucket: several pods
  read and write them, so local disk storage doesn't work.
- An SMTP server, or Postmark, SendGrid, Mailgun or Amazon SES.
- Outbound HTTPS to `api.docspring.com` for the license check (about once an hour; it sends counts only, no documents
  or personal information).
- Your license key and registry credentials from DocSpring.

## Install

### 1. Create the namespace

```bash
kubectl create namespace docspring
# Not needed with metadataFirewall: false (use baseline)
kubectl label namespace docspring pod-security.kubernetes.io/enforce=privileged
```

### 2. Create the database, Redis and bucket

- Create a PostgreSQL database and a user that owns it. The release Job loads the schema into it on the first install.
- Create a Redis instance. Use `rediss://` in the URL when it requires TLS.
- Create the bucket, and give it a CORS rule for DocSpring's origin: browsers upload template files straight to it.
  For S3:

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

- Give DocSpring access to the bucket. On EKS, use an IAM role for the chart's ServiceAccount, with IRSA
  (`serviceAccount.annotations`) or an EKS Pod Identity association, and no access keys. Elsewhere, set
  `DOCSPRING_AWS_ACCESS_KEY_ID` and `DOCSPRING_AWS_ACCESS_KEY_SECRET` (in `secrets.extra`). For Google Cloud Storage,
  set `DOCSPRING_GCS_UPLOADS_BUCKET` and an HMAC key (`DOCSPRING_GCS_ACCESS_KEY_ID` and
  `DOCSPRING_GCS_ACCESS_KEY_SECRET`).
- Set the bucket's region (`DOCSPRING_AWS_UPLOADS_S3_REGION`) explicitly. The containers block the cloud metadata
  address, so DocSpring can't read the region, or a node's instance role credentials, from it.

### 3. Write your values file

Start from [`docspring-enterprise/values.example.yaml`](docspring-enterprise/values.example.yaml) (an EKS install),
and read the comments in [`docspring-enterprise/values.yaml`](docspring-enterprise/values.yaml) for everything else.
The settings you must give:

| Value                                   | Environment variable                       |
| --------------------------------------- | ------------------------------------------ |
| `domain`                                | `DOCSPRING_DOMAIN_NAME`                    |
| `secrets.license`                       | `DOCSPRING_LICENSE`                        |
| `secrets.databaseUrl`                   | `DATABASE_URL`                             |
| `secrets.redisUrl`                      | `REDIS_URL`                                |
| `secrets.secretKeyBase`                 | `SECRET_KEY_BASE`                          |
| `secrets.submissionDataEncryptionKey`   | `DOCSPRING_SUBMISSION_DATA_ENCRYPTION_KEY` |
| `secrets.adminEmail` (first install)    | `DOCSPRING_ADMIN_EMAIL`                    |
| `secrets.adminPassword` (first install) | `DOCSPRING_ADMIN_PASSWORD`                 |

Generate the two keys once:

```bash
openssl rand -hex 64   # secrets.secretKeyBase
openssl rand -hex 32   # secrets.submissionDataEncryptionKey
```

The encryption key encrypts stored data. Never change or lose it: keep a copy somewhere safe, outside the cluster.

Other settings that aren't secret go in `env`, and other secrets (SMTP password, access keys, API tokens) in
`secrets.extra`. Quote numbers in both (`DOCSPRING_SMTP_PORT: "587"`).

#### Keeping the secrets out of your values file

To manage the secrets yourself (External Secrets, Sealed Secrets, Vault or plain `kubectl`), create a Secret whose
keys are the environment variable names, and set `secrets.existingSecret` to its name. Create it before you install:
the release Job reads it before the chart creates anything else.

```bash
kubectl create secret generic docspring-env -n docspring \
  --from-literal=DOCSPRING_LICENSE='...' \
  --from-literal=DATABASE_URL='postgres://docspring:...@db.example.com:5432/docspring' \
  --from-literal=REDIS_URL='rediss://redis.example.com:6379/0' \
  --from-literal=SECRET_KEY_BASE='<from openssl rand -hex 64>' \
  --from-literal=DOCSPRING_SUBMISSION_DATA_ENCRYPTION_KEY='<from openssl rand -hex 32>' \
  --from-literal=DOCSPRING_ADMIN_EMAIL='admin@example.com' \
  --from-literal=DOCSPRING_ADMIN_PASSWORD='...'
```

Add `DATABASE_URL_DIRECT` when `DATABASE_URL` goes through PgBouncer in transaction mode: GoodJob, the release Job
and the scheduled tasks connect with it instead. The pods don't restart when you change a Secret you manage: run
`kubectl rollout restart deployment -n docspring -l app.kubernetes.io/instance=docspring-enterprise` afterwards.

#### Registry credentials

Either let the chart create the pull Secret (`imageCredentials.create: true` with the username and password DocSpring
sent you), or create it yourself and list it in `imagePullSecrets`:

```bash
kubectl create secret docker-registry docspring-registry -n docspring \
  --docker-server=https://index.docker.io/v1/ \
  --docker-username='...' --docker-password='...'
```

### 4. Install

From DocSpring's OCI registry:

```bash
helm install docspring-enterprise oci://ghcr.io/docspring/charts/docspring-enterprise \
  --version 1.0.0 --namespace docspring --values values.yaml --timeout 30m
```

Or from a checkout of this repository:

```bash
helm install docspring-enterprise ./kubernetes/docspring-enterprise \
  --namespace docspring --values values.yaml --timeout 30m
```

Helm first runs the release Job, which loads the database schema and creates the admin user, then creates the
Deployments and CronJobs. `--timeout` is how long Helm waits for the release Job (the default is 5 minutes). If the
Job fails, Helm stops and nothing else is created: read its logs with
`kubectl logs -n docspring job/docspring-enterprise-release`.

### 5. Check it

```bash
kubectl get pods -n docspring
# Postgres, Redis, the Rails cache, S3 uploads and Sidekiq jobs
kubectl exec -n docspring deploy/docspring-enterprise-web -- run_as_deploy rake checks:health_check
```

Point your DNS record at the load balancer, open `https://<your domain>` and sign in with the admin email and
password. Change the password. You can then remove `secrets.adminEmail` and `secrets.adminPassword` from your values
(they're only used to create that first user), but remove both: the chart refuses an admin email without a password.

## Upgrades

Each DocSpring Enterprise release is an image tag, listed at https://docspring.com/enterprise-releases. Pin it in
your values (`image.tag: "c648191044"`): when `image.tag` is empty, the chart runs its own `appVersion`, so a newer
chart would also upgrade DocSpring.

```bash
helm upgrade docspring-enterprise oci://ghcr.io/docspring/charts/docspring-enterprise \
  --version 1.0.0 --namespace docspring --values values.yaml --timeout 30m
```

The release Job runs the new release's migrations first, then the Deployments roll over one pod at a time. If the
Job fails, the upgrade stops and the old release keeps running.

### Rollbacks

Our migrations keep the previous release working, because its pods keep serving while a rolling upgrade runs. So
`helm rollback` to the release you had before works without touching the database (the release Job doesn't run on a
rollback). Before going back further than one release, contact DocSpring support: restoring a database backup is the
only way to undo a migration.

## Values

| Group                                           | What it does                                                                                  |
| ----------------------------------------------- | --------------------------------------------------------------------------------------------- |
| `image`, `imagePullSecrets`, `imageCredentials` | The image, its tag or digest, and the registry credentials                                    |
| `domain`, `forceSsl`, `env`                     | Settings that aren't secret, in a ConfigMap                                                   |
| `secrets`                                       | The secrets, in a Secret the chart creates, or `existingSecret`                               |
| `extraEnv`, `extraEnvFrom`                      | More environment variables or sources (`valueFrom`, a Secret from External Secrets)           |
| `web`, `worker`, `worker_gj`                    | Each component: replicas, resources, env, probes, autoscaling, PodDisruptionBudget, placement |
| `release`                                       | The release hook Job: retries, deadline, how long it's kept                                   |
| `scheduledTasks`                                | The hourly, daily and weekly CronJobs: schedules, time zone, deadlines, history               |
| `nodeSelector`, `tolerations`, `affinity`       | Placement for every pod; a component's own setting replaces these                             |
| `podSecurityContext`, `topologySpread`          | Pod security settings, and spreading pods across nodes and zones                              |
| `serviceAccount`                                | The ServiceAccount and its annotations (IRSA)                                                 |
| `service`, `ingress`, `httpRoute`               | How traffic reaches the web pods                                                              |
| `networkPolicy`                                 | Optional NetworkPolicies                                                                      |

The defaults follow DocSpring's recommendations: two web pods (1 CPU, 1.5 GiB each), two Sidekiq workers (1 CPU,
3 GiB) and one GoodJob worker (0.5 CPU, 1 GiB). Memory limits equal requests, and there are no CPU limits.

## Ingress, load balancers and timeouts

Raise your load balancer's limits for DocSpring:

- **Request body size:** uploads can be up to about 100 MB.
- **Timeouts:** some Admin API requests (account imports and exports) take up to 210 seconds.

| Ingress controller or load balancer | Settings                                                                                                                                                                                                                        |
| ----------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| AWS Load Balancer Controller (ALB)  | No body size limit. `alb.ingress.kubernetes.io/load-balancer-attributes: idle_timeout.timeout_seconds=240`                                                                                                                      |
| ingress-nginx                       | `nginx.ingress.kubernetes.io/proxy-body-size: "100m"`, `nginx.ingress.kubernetes.io/proxy-read-timeout: "240"`, `nginx.ingress.kubernetes.io/proxy-send-timeout: "240"`, `nginx.ingress.kubernetes.io/proxy-buffer-size: "32k"` |
| F5 NGINX Ingress Controller         | `nginx.org/client-max-body-size: "100m"`, `nginx.org/proxy-read-timeout: "240s"`, `nginx.org/proxy-send-timeout: "240s"`                                                                                                        |
| Traefik                             | No body size limit by default. Raise the entry point's `transport.respondingTimeouts.readTimeout` if large uploads on slow connections time out                                                                                 |
| GKE Ingress                         | A `BackendConfig` with `timeoutSec: 240`, attached to the Service with `service.annotations` (`cloud.google.com/backend-config`)                                                                                                |
| Azure Application Gateway           | `appgw.ingress.kubernetes.io/request-timeout: "240"`. With its WAF on, raise the file upload limit above 100 MB                                                                                                                 |

The community ingress-nginx project stopped development in March 2026. Prefer a maintained controller or Gateway API
for new clusters.

For TLS with cert-manager, add its annotation and a `tls` entry:

```yaml
ingress:
  enabled: true
  className: nginx
  annotations:
    cert-manager.io/cluster-issuer: letsencrypt
  tls:
    - secretName: docspring-tls
      hosts: [docspring.example.com]
```

With an ALB, put the ACM certificate in `alb.ingress.kubernetes.io/certificate-arn` and leave `tls` empty.

Leave `forceSsl` on (the default) whenever TLS ends at the load balancer: DocSpring then generates `https` links and
redirects plain HTTP.

### Gateway API

Set `httpRoute.enabled: true` and name your Gateway in `httpRoute.parentRefs`. The chart creates only the HTTPRoute
(`gateway.networking.k8s.io/v1`); the Gateway, its listeners and certificates are yours. Body size limits and timeouts
are set on your Gateway implementation's own policy resources (or `httpRoute.timeouts`, if it supports them).

### Other host names

If you set `DOCSPRING_APP_DOMAIN_NAME`, `DOCSPRING_API_DOMAIN_NAME` or `DOCSPRING_ADMIN_DOMAIN_NAME` in `env`, add
those names to `ingress.hosts` (or `httpRoute.hostnames`) and to your certificate.

## Cloud notes

### Amazon EKS

- Run DocSpring on EC2 nodes (managed node groups or Karpenter), not Fargate.
- Use the AWS Load Balancer Controller's ALB with an ACM certificate (see `values.example.yaml`).
- Give the pods S3 access with IRSA (`serviceAccount.annotations: {eks.amazonaws.com/role-arn: ...}`) or an EKS Pod
  Identity association for the ServiceAccount `docspring-enterprise`. The pod's `fsGroup: 9000` (the default) lets
  the `deploy` user read the token files both of them mount.
- The release hook Job runs under a copy of the ServiceAccount (`docspring-enterprise-release-hook`) that has the same
  annotations, so IRSA works for it, but a Pod Identity association for the main ServiceAccount doesn't cover it. The
  release command doesn't need AWS access.
- With `networkPolicy.enabled`, EKS Pod Identity needs an egress rule to its agent (169.254.170.23, port 80): see
  `networkPolicy.egress.extra` in `values.yaml`.
- RDS for PostgreSQL and ElastiCache (Redis OSS) work. Use `rediss://` when in-transit encryption is on.
- Don't rely on the nodes' instance role for S3: the containers block the instance metadata address, so the AWS SDK
  can't reach it. Use IRSA, EKS Pod Identity or access keys.

### Google GKE

- GKE Standard works as it is. GKE Autopilot needs the `allow-net-admin` workload policy
  (`gcloud container clusters update <cluster> --workload-policies=allow-net-admin`).
- Use Google Cloud Storage with an HMAC key (`DOCSPRING_GCS_*`), or an S3 bucket. Workload Identity doesn't apply to
  DocSpring's storage, and the containers block the metadata server, which Workload Identity relies on.
- Cloud SQL for PostgreSQL (over a private IP) and Memorystore for Redis work.

### Azure AKS

- DocSpring stores files in S3 or Google Cloud Storage, not Azure Blob Storage, so use an S3 or GCS bucket.
- Azure Database for PostgreSQL (Flexible Server) and Azure Cache for Redis work. Azure's Redis requires TLS: use
  `rediss://` and port 6380 (or 10000 on Azure Managed Redis).
- AKS namespaces have no Pod Security Admission label by default; if your cluster enforces Azure Policy's pod security
  baseline, exempt the DocSpring namespace from the capabilities rule.

## arm64

The image is multi-arch (linux/amd64 and linux/arm64), so each node pulls its own architecture and mixed clusters work
without changes. To run only on arm64 nodes (AWS Graviton, Azure Ampere Altra, Google Axion), set:

```yaml
nodeSelector:
  kubernetes.io/arch: arm64
```

`nodeSelector`, `tolerations` and `affinity` at the top level apply to every pod, including the release Job and the
scheduled tasks. Set them under a component (`web.nodeSelector`) to place that component differently.

## Running commands

```bash
# A Rails console
kubectl exec -it -n docspring deploy/docspring-enterprise-web -- run_as_deploy rails console

# Run a scheduled task now
kubectl create job -n docspring --from=cronjob/docspring-enterprise-daily docspring-daily-manual
```

Always start commands with `run_as_deploy`, which runs them as the `deploy` user.

## PostgreSQL and Redis for a trial

The chart doesn't include PostgreSQL or Redis: run them as managed services in production. For a trial cluster:

- PostgreSQL: the [CloudNativePG](https://cloudnative-pg.io/) operator, or any PostgreSQL 14 or later chart.
- Redis: a Redis 6.2 or later chart, or a Redis-compatible one such as Valkey. Bitnami's charts changed their image
  terms in 2025, so check that the images they pull are still published before you use them.

Back up the trial database if the trial turns into production: the encryption key and the database go together.

## Uninstall

```bash
helm uninstall docspring-enterprise --namespace docspring
```

This removes the Deployments, CronJobs, Service, Ingress, ConfigMap and the chart's Secret. Your database, Redis and
bucket aren't touched. If an install or upgrade failed, the release hook's copies of the settings and registry
credentials (`docspring-enterprise-release-hook*`) may remain: delete them with
`kubectl delete secret,serviceaccount -n docspring -l app.kubernetes.io/instance=docspring-enterprise,app.kubernetes.io/component=release`.

## Working on the chart

See [AGENTS.md](AGENTS.md) for how to render and validate it.
