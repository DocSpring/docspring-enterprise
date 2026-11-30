#!/usr/bin/env bash
# Upgrades to another DocSpring release: ./update.sh <version>
# Backs up the database, sets IMAGE_TAG in .env, pulls the image, migrates the database and restarts the
# services. Read the release's notes first: https://docspring.com/enterprise-releases
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${1:-}"
if ! [[ "$VERSION" =~ ^[0-9a-f]{7,40}$ ]]; then
  echo "Usage: ./update.sh <version>   (such as c648191044, from https://docspring.com/enterprise-releases)" >&2
  exit 1
fi
if [ ! -f .env ]; then
  echo "ERROR: .env not found. Run ./setup.sh first." >&2
  exit 1
fi

CURRENT="$(sed -n 's/^IMAGE_TAG=//p' .env)"
echo "=> Upgrading from ${CURRENT:-unknown} to ${VERSION}"

echo "=> Pulling the image"
docker pull "docspringcom/docspring-enterprise:${VERSION}"

echo "=> Backing up the database"
./backup.sh

sed -i.bak "s/^IMAGE_TAG=.*/IMAGE_TAG=${VERSION}/" .env && rm -f .env.bak

# The release service migrates the database before web and the workers start on the new image
echo "=> Migrating the database and restarting"
docker compose up -d --remove-orphans --wait

# Migrations keep the previous release working, so going back needs no restore
echo "=> Running ${VERSION}. To go back: ./update.sh ${CURRENT:-<version>}"
