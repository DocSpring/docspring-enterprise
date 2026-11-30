#!/usr/bin/env bash
# Backs up the database to ./backups/docspring-<time>.dump (pg_dump's custom format), Redis (its job queues) to
# ./backups/redis-<time>.rdb, and the uploads volume when files are kept on this server. Keeps the last KEEP backups of
# each (default 14). Copy them somewhere off this server. README.md, "Restore", restores them.
set -euo pipefail
cd "$(dirname "$0")"

KEEP="${KEEP:-14}"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p backups
chmod 700 backups

docker compose exec -T postgres pg_dump -U docspring -d docspring --format=custom > "backups/docspring-${STAMP}.dump"
echo "Wrote backups/docspring-${STAMP}.dump"

# The job queues: a submission waiting for its PDF has a job here, so a database restored without them has
# submissions that stay pending
# (valkey-cli reports its progress on stderr, shown only when it fails)
if ! log="$(docker compose exec -T redis valkey-cli --rdb - 2>&1 > "backups/redis-${STAMP}.rdb")"; then
  echo "$log" >&2
  exit 1
fi
echo "Wrote backups/redis-${STAMP}.rdb"

if ! grep -q '^DOCSPRING_AWS_UPLOADS_S3_BUCKET=.' .env && ! grep -q '^DOCSPRING_GCS_UPLOADS_BUCKET=.' .env; then
  docker compose run --rm --no-deps --entrypoint tar -v "$(pwd)/backups:/backups" release \
    -czf "/backups/uploads-${STAMP}.tar.gz" -C /app/public uploads
  echo "Wrote backups/uploads-${STAMP}.tar.gz"
fi

# The newest KEEP of each kind
for prefix in docspring redis uploads; do
  find backups -maxdepth 1 -name "${prefix}-*" -type f | sort -r | tail -n "+$((KEEP + 1))" | xargs -r rm -f
done
