#!/usr/bin/env bash
# Writes .env from .env.example with new random secrets. Refuses to overwrite an existing .env: its secrets encrypt
# your data.
set -euo pipefail
cd "$(dirname "$0")"

if [ -e .env ]; then
  echo "ERROR: .env already exists. Edit it instead (and keep its secrets: they encrypt your data)." >&2
  exit 1
fi
if ! command -v openssl > /dev/null; then
  echo "ERROR: openssl is needed to generate the secrets." >&2
  exit 1
fi

umask 077
cp .env.example .env
# Each placeholder gets its own value, with the length each setting needs
replace() {
  local name="$1" value="$2"
  sed -i.bak "s|^${name}=__GENERATED__$|${name}=${value}|" .env && rm -f .env.bak
}
replace POSTGRES_PASSWORD "$(openssl rand -hex 24)"
replace SECRET_KEY_BASE "$(openssl rand -hex 64)"
replace DOCSPRING_SUBMISSION_DATA_ENCRYPTION_KEY "$(openssl rand -hex 32)"
replace DOCSPRING_ADMIN_PASSWORD "$(openssl rand -hex 16)"

if grep -q '__GENERATED__' .env; then
  echo "ERROR: a secret wasn't generated in .env" >&2
  exit 1
fi

cat << 'EOF'
Wrote .env with new secrets (readable only by you). Next:
  1. Edit .env: DOCSPRING_LICENSE, DOCSPRING_DOMAIN_NAME, DOCSPRING_ADMIN_EMAIL, and email and file storage settings.
  2. Log in to DocSpring's registry: docker login -u <username from DocSpring>
  3. docker compose up -d
  4. sudo ./install-schedule.sh
Your admin password is DOCSPRING_ADMIN_PASSWORD in .env.
EOF
