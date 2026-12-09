{{/*
Names. The full name is cut to 40 characters: a CronJob's name can be at most 52, and its suffix (-hourly, -daily,
-weekly) has to fit.
*/}}
{{- define "docspring.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 40 | trimSuffix "-" }}
{{- end }}

{{- define "docspring.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 40 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 40 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 40 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{- define "docspring.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "docspring.imageTag" -}}
{{- .Values.image.tag | default .Chart.AppVersion | toString }}
{{- end }}

{{- define "docspring.image" -}}
{{- if .Values.image.digest }}
{{- printf "%s@%s" .Values.image.repository .Values.image.digest }}
{{- else }}
{{- printf "%s:%s" .Values.image.repository (include "docspring.imageTag" .) }}
{{- end }}
{{- end }}

{{- define "docspring.selectorLabels" -}}
app.kubernetes.io/name: {{ include "docspring.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{- define "docspring.labels" -}}
helm.sh/chart: {{ include "docspring.chart" . }}
{{ include "docspring.selectorLabels" . }}
app.kubernetes.io/version: {{ include "docspring.imageTag" . | trunc 63 | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: docspring-enterprise
{{- with .Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end }}

{{/* Names of the objects the pods load their settings from */}}
{{- define "docspring.configMapName" -}}
{{- printf "%s-config" (include "docspring.fullname" .) }}
{{- end }}

{{- define "docspring.secretName" -}}
{{- if .Values.secrets.existingSecret }}
{{- .Values.secrets.existingSecret }}
{{- else }}
{{- printf "%s-secrets" (include "docspring.fullname" .) }}
{{- end }}
{{- end }}

{{- define "docspring.registrySecretName" -}}
{{- printf "%s-registry" (include "docspring.fullname" .) }}
{{- end }}

{{- define "docspring.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "docspring.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
The release hook's copies. A pre-install hook runs before Helm creates the chart's other objects, so on a first
install the ConfigMap, Secret, registry Secret and ServiceAccount don't exist yet. The release Job gets copies of them,
created as hooks just before it and deleted once it succeeds.
*/}}
{{- define "docspring.hookName" -}}
{{- printf "%s-release-hook" (include "docspring.fullname" .) }}
{{- end }}

{{/* The ConfigMap's data: the settings that aren't secret */}}
{{- define "docspring.configData" -}}
DOCSPRING_DOMAIN_NAME: {{ .Values.domain | quote }}
DOCSPRING_FORCE_SSL: {{ ternary "true" "false" .Values.forceSsl | quote }}
{{- range $key, $value := .Values.env }}
{{ $key }}: {{ $value | toString | quote }}
{{- end }}
{{- end }}

{{/* The Secret's data (base64), when the chart creates the Secret */}}
{{- define "docspring.secretData" -}}
{{- $s := .Values.secrets }}
DOCSPRING_LICENSE: {{ $s.license | b64enc | quote }}
DATABASE_URL: {{ $s.databaseUrl | b64enc | quote }}
REDIS_URL: {{ $s.redisUrl | b64enc | quote }}
SECRET_KEY_BASE: {{ $s.secretKeyBase | b64enc | quote }}
DOCSPRING_SUBMISSION_DATA_ENCRYPTION_KEY: {{ $s.submissionDataEncryptionKey | b64enc | quote }}
{{- with $s.databaseUrlDirect }}
DATABASE_URL_DIRECT: {{ . | b64enc | quote }}
{{- end }}
{{- with $s.adminEmail }}
DOCSPRING_ADMIN_EMAIL: {{ . | b64enc | quote }}
{{- end }}
{{- with $s.adminPassword }}
DOCSPRING_ADMIN_PASSWORD: {{ . | b64enc | quote }}
{{- end }}
{{- range $key, $value := $s.extra }}
{{ $key }}: {{ $value | toString | b64enc | quote }}
{{- end }}
{{- end }}

{{- define "docspring.dockerConfigJson" -}}
{{- $c := .Values.imageCredentials }}
{{- $auth := printf "%s:%s" $c.username $c.password | b64enc }}
{{- $entry := dict "username" $c.username "password" $c.password "auth" $auth }}
{{- with $c.email }}{{ $_ := set $entry "email" . }}{{ end }}
{{- dict "auths" (dict $c.registry $entry) | toJson | b64enc }}
{{- end }}

{{/*
Checks the values and fails with a message that says what to set. Rendered from configmap.yaml, which every install
has.
*/}}
{{- define "docspring.validate" -}}
{{- $domain := required "domain is required: the host name people use to reach DocSpring, such as docspring.example.com (DOCSPRING_DOMAIN_NAME)" .Values.domain }}
{{- if or (contains "://" $domain) (contains "/" $domain) }}
{{- fail (printf "domain must be a host name such as docspring.example.com, without https:// or a path (got %q)" $domain) }}
{{- end }}
{{- $s := .Values.secrets }}
{{- if $s.existingSecret }}
{{- range $key := list "license" "databaseUrl" "databaseUrlDirect" "redisUrl" "secretKeyBase" "submissionDataEncryptionKey" "adminEmail" "adminPassword" }}
{{- if index $s $key }}
{{- fail (printf "secrets.existingSecret is set, so the chart creates no Secret and secrets.%s would be ignored. Put it in the existing Secret as its environment variable instead, or leave secrets.existingSecret empty." $key) }}
{{- end }}
{{- end }}
{{- if $s.extra }}
{{- fail "secrets.existingSecret is set, so the chart creates no Secret and secrets.extra would be ignored. Put those settings in the existing Secret instead." }}
{{- end }}
{{- else }}
{{- $_ := required "secrets.license is required: your DocSpring Enterprise license key (or set secrets.existingSecret)" $s.license }}
{{- $db := required "secrets.databaseUrl is required: postgres://USER:PASSWORD@HOST:5432/DATABASE (or set secrets.existingSecret)" $s.databaseUrl }}
{{- if not (regexMatch "^postgres(ql)?://" $db) }}
{{- fail "secrets.databaseUrl must start with postgres:// or postgresql://" }}
{{- end }}
{{- $redis := required "secrets.redisUrl is required: redis://HOST:6379/0, or rediss:// for TLS (or set secrets.existingSecret)" $s.redisUrl }}
{{- if not (regexMatch "^rediss?://" $redis) }}
{{- fail "secrets.redisUrl must start with redis:// or rediss://" }}
{{- end }}
{{- $_ := required "secrets.secretKeyBase is required: generate it with `openssl rand -hex 64` (or set secrets.existingSecret)" $s.secretKeyBase }}
{{- $key := required "secrets.submissionDataEncryptionKey is required: generate it once with `openssl rand -hex 32` and keep a copy somewhere safe (or set secrets.existingSecret)" $s.submissionDataEncryptionKey }}
{{- if not (regexMatch "^[0-9a-fA-F]{64}$" $key) }}
{{- fail "secrets.submissionDataEncryptionKey must be 64 hex characters, such as the output of `openssl rand -hex 32`" }}
{{- end }}
{{- if and $s.adminEmail (not $s.adminPassword) }}
{{- fail "secrets.adminEmail is set without secrets.adminPassword: the release Job needs both to create the first admin user" }}
{{- end }}
{{- end }}
{{- /* Files must go to a bucket: the web and worker pods each read and write them, so a pod's own disk loses them
  (a template's PDF uploaded to web is missing on the worker that processes it). Settings in an existing Secret or
  extraEnvFrom can't be seen here. */}}
{{- if not (or $s.existingSecret .Values.extraEnvFrom) }}
{{- $names := concat (keys .Values.env) (keys (default dict $s.extra)) }}
{{- range .Values.extraEnv }}{{- $names = append $names .name }}{{- end }}
{{- $buckets := list "DOCSPRING_AWS_UPLOADS_S3_BUCKET" "AWS_UPLOADS_S3_BUCKET" "DOCSPRING_GCS_UPLOADS_BUCKET" "GCS_UPLOADS_BUCKET" "DOCSPRING_MINIO_UPLOADS_BUCKET" "MINIO_UPLOADS_BUCKET" }}
{{- $found := false }}
{{- range $buckets }}{{- if has . $names }}{{- $found = true }}{{- end }}{{- end }}
{{- if not $found }}
{{- fail "File storage is required: set env.DOCSPRING_AWS_UPLOADS_S3_BUCKET and env.DOCSPRING_AWS_UPLOADS_S3_REGION (an S3 bucket), or env.DOCSPRING_GCS_UPLOADS_BUCKET (Google Cloud Storage). Several pods read and write the files, so a pod's own disk doesn't work." }}
{{- end }}
{{- end }}
{{- range $key := list "DOCSPRING_LICENSE" "DATABASE_URL" "DATABASE_URL_DIRECT" "REDIS_URL" "SECRET_KEY_BASE" "DOCSPRING_SUBMISSION_DATA_ENCRYPTION_KEY" "DOCSPRING_ADMIN_PASSWORD" "DOCSPRING_DOMAIN_NAME" "DOCSPRING_FORCE_SSL" }}
{{- if hasKey $.Values.env $key }}
{{- fail (printf "env.%s: set it with its own value (domain, forceSsl or secrets.*) instead: env goes into a ConfigMap, which isn't for secrets" $key) }}
{{- end }}
{{- end }}
{{- range $key, $_ := .Values.secrets.extra }}
{{- if has $key (list "DOCSPRING_LICENSE" "DATABASE_URL" "DATABASE_URL_DIRECT" "REDIS_URL" "SECRET_KEY_BASE" "DOCSPRING_SUBMISSION_DATA_ENCRYPTION_KEY" "DOCSPRING_ADMIN_EMAIL" "DOCSPRING_ADMIN_PASSWORD" "DOCSPRING_DOMAIN_NAME" "DOCSPRING_FORCE_SSL") }}
{{- fail (printf "secrets.extra.%s: set it with its own value (domain, forceSsl or the secrets.* value) instead" $key) }}
{{- end }}
{{- if hasKey $.Values.env $key }}
{{- fail (printf "%s is in both env and secrets.extra: set it in one of them" $key) }}
{{- end }}
{{- end }}
{{- if .Values.imageCredentials.create }}
{{- $_ := required "imageCredentials.username is required when imageCredentials.create is true" .Values.imageCredentials.username }}
{{- $_ := required "imageCredentials.password is required when imageCredentials.create is true" .Values.imageCredentials.password }}
{{- $_ := required "imageCredentials.registry is required when imageCredentials.create is true" .Values.imageCredentials.registry }}
{{- end }}
{{- if and .Values.httpRoute.enabled (not .Values.httpRoute.parentRefs) }}
{{- fail "httpRoute.parentRefs is required when httpRoute.enabled is true: name the Gateway the route attaches to" }}
{{- end }}
{{- if not (or .Values.web.enabled .Values.worker.enabled .Values.worker_gj.enabled) }}
{{- fail "web, worker and worker_gj are all turned off: DocSpring needs all three" }}
{{- end }}
{{- end }}

{{/* A command string from values, as a JSON list for the container's command */}}
{{- define "docspring.command" -}}
{{- if not (trim (toString .)) }}{{ fail "a command is empty: every component, the release Job and each scheduled task needs one" }}{{ end }}
{{- regexSplit "\\s+" (trim .) -1 | toJson }}
{{- end }}

{{/*
The container securityContext from reference/deployment.yml. Every container the chart runs gets it, and it isn't a
value: the container starts as root so run_as_deploy can add the firewall rule that blocks the cloud metadata address
and switch to the unprivileged `deploy` user, so never add runAsNonRoot or runAsUser.
*/}}
{{- define "docspring.containerSecurityContext" -}}
allowPrivilegeEscalation: false
readOnlyRootFilesystem: false
capabilities:
  drop:
    - ALL
  add:
    {{- if .Values.metadataFirewall }}
    - NET_ADMIN
    {{- end }}
    - SETUID
    - SETGID
    - KILL
seccompProfile:
  type: RuntimeDefault
{{- end }}

{{- define "docspring.imagePullSecrets" -}}
{{- $root := .root }}
{{- $names := list }}
{{- if $root.Values.imageCredentials.create }}
{{- $names = append $names (ternary (printf "%s-registry" (include "docspring.hookName" $root)) (include "docspring.registrySecretName" $root) .hook) }}
{{- end }}
{{- range $root.Values.imagePullSecrets }}
{{- if kindIs "string" . }}
{{- $names = append $names . }}
{{- else }}
{{- $names = append $names .name }}
{{- end }}
{{- end }}
{{- if $names }}
imagePullSecrets:
{{- range $names }}
  - name: {{ . }}
{{- end }}
{{- end }}
{{- end }}

{{/* Annotations that restart the pods when the chart's settings change */}}
{{- define "docspring.checksums" -}}
checksum/config: {{ include "docspring.configData" . | sha256sum }}
{{- if not .Values.secrets.existingSecret }}
checksum/secrets: {{ include "docspring.secretData" . | sha256sum }}
{{- end }}
{{- end }}

{{- define "docspring.topologySpread" -}}
{{- $root := .root }}
{{- $component := .component }}
{{- range $root.Values.topologySpread.topologyKeys }}
- maxSkew: 1
  topologyKey: {{ . }}
  whenUnsatisfiable: {{ $root.Values.topologySpread.whenUnsatisfiable }}
  labelSelector:
    matchLabels:
      {{- include "docspring.selectorLabels" $root | nindent 6 }}
      app.kubernetes.io/component: {{ $component }}
  matchLabelKeys:
    - pod-template-hash
{{- end }}
{{- end }}

{{/*
A pod spec for every workload. Arguments (a dict):
  root       the chart's root context
  component  the component label (web, worker, worker-gj, release, hourly, ...)
  cfg        the component's values
  hook       true for the release hook Job, which loads the hook copies
  web        true for the web server: its port, probes and preStop sleep
  directDb   true for GoodJob, the release Job and the scheduled tasks, which need a direct database connection (the
             scheduled tasks take a PostgreSQL session lock so two runs never overlap): their DATABASE_URL comes
             from the Secret's DATABASE_URL_DIRECT when it has one. run_as_deploy always connects with DATABASE_URL.
  spread     true to add the topology spread constraints
  restartPolicy  for Jobs (Never or OnFailure)
*/}}
{{- define "docspring.podSpec" -}}
{{- $root := .root }}
{{- $cfg := .cfg }}
{{- $values := $root.Values }}
{{- $existing := $values.secrets.existingSecret }}
{{- $direct := and .directDb (or $values.secrets.databaseUrlDirect $existing) }}
{{- if .restartPolicy }}
restartPolicy: {{ .restartPolicy }}
{{- end }}
serviceAccountName: {{ ternary (include "docspring.hookName" $root) (include "docspring.serviceAccountName" $root) (and .hook $values.serviceAccount.create) }}
automountServiceAccountToken: {{ $values.serviceAccount.automountServiceAccountToken }}
{{- include "docspring.imagePullSecrets" (dict "root" $root "hook" .hook) }}
{{- with $values.podSecurityContext }}
securityContext:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with (default $values.priorityClassName $cfg.priorityClassName) }}
priorityClassName: {{ . }}
{{- end }}
{{- if hasKey $cfg "terminationGracePeriodSeconds" }}
terminationGracePeriodSeconds: {{ $cfg.terminationGracePeriodSeconds }}
{{- end }}
{{- with (default $values.nodeSelector $cfg.nodeSelector) }}
nodeSelector:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with (default $values.tolerations $cfg.tolerations) }}
tolerations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with (default $values.affinity $cfg.affinity) }}
affinity:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- if .spread }}
{{- if $cfg.topologySpreadConstraints }}
topologySpreadConstraints:
  {{- toYaml $cfg.topologySpreadConstraints | nindent 2 }}
{{- else if $values.topologySpread.enabled }}
topologySpreadConstraints:
  {{- include "docspring.topologySpread" (dict "root" $root "component" .component) | trim | nindent 2 }}
{{- end }}
{{- end }}
containers:
  - name: {{ .component }}
    image: {{ include "docspring.image" $root | quote }}
    imagePullPolicy: {{ $values.image.pullPolicy }}
    command: {{ include "docspring.command" $cfg.command }}
    securityContext:
      {{- include "docspring.containerSecurityContext" $root | nindent 6 }}
    envFrom:
      {{- if .hook }}
      - secretRef:
          name: {{ include "docspring.hookName" $root }}
      {{- if $values.secrets.existingSecret }}
      - secretRef:
          name: {{ $values.secrets.existingSecret }}
      {{- end }}
      {{- else }}
      - configMapRef:
          name: {{ include "docspring.configMapName" $root }}
      - secretRef:
          name: {{ include "docspring.secretName" $root }}
      {{- end }}
      {{- with $values.extraEnvFrom }}
      {{- toYaml . | nindent 6 }}
      {{- end }}
    {{- if or $cfg.env $values.extraEnv $direct }}
    env:
      {{- if $direct }}
      - name: DATABASE_URL
        valueFrom:
          secretKeyRef:
            name: {{ ternary (include "docspring.hookName" $root) (include "docspring.secretName" $root) (and .hook (not $existing)) }}
            key: DATABASE_URL_DIRECT
            {{- if $existing }}
            # Without the key, DATABASE_URL stays as the Secret sets it
            optional: true
            {{- end }}
      {{- end }}
      {{- range $key, $value := $cfg.env }}
      - name: {{ $key }}
        value: {{ $value | toString | quote }}
      {{- end }}
      {{- with $values.extraEnv }}
      {{- toYaml . | nindent 6 }}
      {{- end }}
    {{- end }}
    {{- if .web }}
    ports:
      - name: http
        containerPort: 4001
        protocol: TCP
    {{- end }}
    {{- with $cfg.startupProbe }}
    startupProbe:
      {{- toYaml . | nindent 6 }}
    {{- end }}
    {{- with $cfg.livenessProbe }}
    livenessProbe:
      {{- toYaml . | nindent 6 }}
    {{- end }}
    {{- with $cfg.readinessProbe }}
    readinessProbe:
      {{- toYaml . | nindent 6 }}
    {{- end }}
    {{- if and .web $cfg.preStopSleepSeconds }}
    lifecycle:
      preStop:
        exec:
          command: ["sleep", {{ $cfg.preStopSleepSeconds | toString | quote }}]
    {{- end }}
    {{- with $cfg.resources }}
    resources:
      {{- toYaml . | nindent 6 }}
    {{- end }}
    {{- with $values.extraVolumeMounts }}
    volumeMounts:
      {{- toYaml . | nindent 6 }}
    {{- end }}
{{- with $values.extraVolumes }}
volumes:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{/* Pod metadata (labels and annotations) for a workload. Same arguments as docspring.podSpec. */}}
{{- define "docspring.podMetadata" -}}
{{- $root := .root }}
{{- $cfg := .cfg }}
{{- $labels := merge (dict) (include "docspring.selectorLabels" $root | fromYaml) (dict "app.kubernetes.io/component" .component) (default (dict) $cfg.podLabels) (default (dict) $root.Values.podLabels) }}
{{- $annotations := merge (dict) (default (dict) $cfg.podAnnotations) (default (dict) $root.Values.podAnnotations) }}
{{- if not .hook }}
{{- $annotations = merge $annotations (include "docspring.checksums" $root | fromYaml) }}
{{- end }}
labels:
  {{- toYaml $labels | nindent 2 }}
{{- with $annotations }}
annotations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}
