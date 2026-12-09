# kubernetes/: the DocSpring Enterprise Helm chart

The chart is `docspring-enterprise/`. `README.md` is the install guide for customers; this file is for agents changing
or using the chart.

## Keep it in step with reference/deployment.yml

`../reference/deployment.yml` is the contract every deployment folder implements. When it changes, change the chart in
the same PR:

- The commands (`web.command`, `worker.command`, `worker_gj.command`, `release.command`, `scheduledTasks.tasks.*`)
  and cron schedules in `values.yaml` are the contract's strings, word for word. The templates split them on spaces.
- The recommended replicas, CPU and memory are the components' defaults in `values.yaml`.
- The ports, health check paths and required environment variables are in `values.yaml`, `templates/_helpers.tpl`
  (`docspring.validate`, `docspring.secretData`) and `README.md`.

## Invariants

- **Every container gets the contract's securityContext** (`docspring.containerSecurityContext` in
  `templates/_helpers.tpl`): starts as root, drops ALL, adds SETUID, SETGID and KILL (and NET_ADMIN unless
  `metadataFirewall` is false), no privilege escalation, seccomp RuntimeDefault. Nothing else in it is a value. Never add `runAsNonRoot`, `runAsUser` or `privileged`: `run_as_deploy`
  needs root to add the metadata firewall rule and switch to `deploy`. Deployments, the release Job and the CronJobs
  all build their pods with `docspring.podSpec`, so a new workload must too.
- **The release command is a Helm hook Job** (pre-install, pre-upgrade). On a first install the hook runs before the
  chart's other objects exist, so it loads hook copies of the settings, registry Secret and ServiceAccount
  (`templates/release-job.yaml`, weight -10, deleted when it succeeds). Anything new the release Job needs must get a
  hook copy too, or a first install hangs until Helm's timeout.
- **Three CronJobs**: hourly, daily and weekly, always `concurrencyPolicy: Forbid`. Their names (full name plus
  `-weekly`) must stay within 52 characters, which is why the full name is cut to 40.
- No PostgreSQL, Redis or other third-party charts or images in this chart, vendored or as dependencies.
- **Files go to a bucket** (S3 or Google Cloud Storage). `docspring.validate` refuses an install whose settings name
  no bucket: without one each pod keeps files on its own disk, so a template's PDF uploaded to web is missing on the
  worker that processes it. It can't see an existing Secret or `extraEnvFrom`, so it skips the check with those.
- Values the pods read as environment variables must render as strings. The schema refuses unquoted numbers in `env`
  and `secrets.extra`, because Helm reads them as floats (`1000000` becomes `1e+06`).
- `values.schema.json` has `additionalProperties: false` on most objects: add every new value to it.
- No customer names or real secrets anywhere; use docspring.example.com and obvious placeholders.

## Render and validate

Static checks only: never install into a real cluster or pull the image to test a change. `scripts/validate` runs
the checks CI runs. By hand, from this folder:

```bash
cd docspring-enterprise
REQ="--set domain=docspring.example.com --set secrets.license=x --set secrets.databaseUrl=postgres://u:p@db:5432/d \
  --set secrets.redisUrl=redis://r:6379/0 --set secrets.secretKeyBase=x \
  --set secrets.submissionDataEncryptionKey=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef \
  --set env.DOCSPRING_AWS_UPLOADS_S3_BUCKET=b --set env.DOCSPRING_AWS_UPLOADS_S3_REGION=us-east-1"
K="kubeconform -strict -summary -kubernetes-version 1.33.0"

helm lint . --strict -f values.example.yaml
helm template t . $REQ | $K
helm template t . -f values.example.yaml | $K
helm template t . --set domain=docspring.example.com --set secrets.existingSecret=env | $K
# Everything optional on; HTTPRoute is a CRD, so give kubeconform the CRD catalog
helm template t . -f values.example.yaml --set networkPolicy.enabled=true --set worker_gj.autoscaling.enabled=true \
  --set httpRoute.enabled=true --set 'httpRoute.parentRefs[0].name=gw' \
  | $K -schema-location default \
    -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json'
# NOTES.txt, without a cluster
helm install t . -f values.example.yaml --dry-run=client | sed -n '/^NOTES/,$p'
```

Also check that a missing required value fails with a message that says what to set (`helm template t .`).

## Trying a new release image on kind (DocSpring engineers)

Before a release, DocSpring tests its image with this chart on a local kind cluster, with PostgreSQL and Redis (or
Valkey) as plain pods. `kind load docker-image` fails without saying so for a multi-arch image: import the node's
platform with `ctr` instead.

```bash
docker pull --platform linux/arm64 docspringcom/docspring-enterprise:<tag>
docker save --platform linux/arm64 docspringcom/docspring-enterprise:<tag> \
  | docker exec -i <cluster>-control-plane ctr -n k8s.io images import --platform linux/arm64 -
```

Set `image.tag` and `image.pullPolicy: Never`, and run the scheduled tasks by hand with
`kubectl create job --from=cronjob/<release>-hourly <name>` (and `-daily`, `-weekly`).

The install needs a bucket the pods and your Mac both reach, since download links point at it. Run MinIO as a pod
(`docspringcom/ci:minio-<version from .minio-version in the docspring repo>`, imported like the app image) with a
Service, make the bucket from the Mac through a port-forward, and give the cluster's DNS a name your Mac also resolves
to itself: add `rewrite name minio.localtest.me minio.<namespace>.svc.cluster.local` to the `coredns` ConfigMap,
restart CoreDNS, and port-forward 9000. Then set `env.DOCSPRING_MINIO_ENDPOINT: http://minio.localtest.me:9000`,
`env.DOCSPRING_MINIO_UPLOADS_BUCKET`, and `DOCSPRING_MINIO_ACCESS_KEY_ID` and `DOCSPRING_MINIO_SECRET_ACCESS_KEY` in
`secrets.extra`. Set `domain` to the address you port-forward the web Service to (`localhost:8080`) and
`forceSsl: false`.
