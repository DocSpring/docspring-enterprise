#!/usr/bin/env bash
# Backs up the database to ./backups/docspring-<time>.dump (pg_dump's custom format), and the uploads volume when
# files are kept on this server. Keeps the last KEEP backups (default 14). Copy them somewhere off this server.
#
# Restore: docker compose stop web worker worker_gj
#          docker compose exec -T postgres pg_restore -U docspring -d docspring --clean --if-exists < backups/<file>.dump
#          docker compose up -d
set -euo pipefail
cd "$(dirname "$0")"

KEEP="${KEEP:-14}"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p backups
chmod 700 backups

docker compose exec -T postgres pg_dump -U docspring -d docspring --format=custom > "backups/docspring-${STAMP}.dump"
echo "Wrote backups/docspring-${STAMP}.dump"

if ! grep -q '^DOCSPRING_AWS_UPLOADS_S3_BUCKET=.' .env && ! grep -q '^DOCSPRING_GCS_UPLOADS_BUCKET=.' .env; then
  docker compose run --rm --no-deps --entrypoint tar -v "$(pwd)/backups:/backups" release \
    -czf "/backups/uploads-${STAMP}.tar.gz" -C /app/public uploads
  echo "Wrote backups/uploads-${STAMP}.tar.gz"
fi

# The newest KEEP of each kind
for prefix in docspring uploads; do
  find backups -maxdepth 1 -name "${prefix}-*" -type f | sort -r | tail -n "+$((KEEP + 1))" | xargs -r rm -f
done
