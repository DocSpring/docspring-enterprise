# DocSpring Enterprise on Aptible (a Dockerfile deploy). Set the release you want here, then `git push aptible`.
# Every release: https://docspring.com/enterprise-releases
FROM docspringcom/docspring-enterprise:c648191044

# Aptible has no scheduler of its own, so the `cron` service runs DocSpring's three scheduled tasks with supercronic
# (MIT licensed, by Aptible): https://github.com/aptible/supercronic
ARG TARGETARCH
ARG SUPERCRONIC_VERSION=v0.2.51
RUN set -eux; \
  case "${TARGETARCH:-amd64}" in \
    amd64) sha=cc232108374e8e2b537045f2d5eaa1229f619db314c3ba6a14d38b35dc0aa123 ;; \
    arm64) sha=4ae22576a78223d8ccdf5f3b3660a5cbb5288416bf0ca96afc4a36d195932b94 ;; \
    *) echo "Unsupported architecture: ${TARGETARCH}" >&2; exit 1 ;; \
  esac; \
  curl -fsSL -o /usr/local/bin/supercronic \
    "https://github.com/aptible/supercronic/releases/download/${SUPERCRONIC_VERSION}/supercronic-linux-${TARGETARCH:-amd64}"; \
  echo "${sha}  /usr/local/bin/supercronic" | sha256sum -c -; \
  chmod 0755 /usr/local/bin/supercronic
COPY crontab /etc/docspring-crontab
