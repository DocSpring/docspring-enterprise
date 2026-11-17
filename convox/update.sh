#!/usr/bin/env bash
# Deploys convox.yml to your rack: builds a release, migrates the database with it, then promotes it (a rolling
# deploy, with no downtime). Run it after changing the image tag in convox.yml, or any other setting there.
set -euo pipefail
cd "$(dirname "$0")"

if ! [ -f .rack_name ]; then
  echo "ERROR: .rack_name not found. Run ./install.rb first, or write your rack's name to .rack_name." >&2
  exit 1
fi
RACK_NAME="$(cat .rack_name)"

echo "[${RACK_NAME}] => Building a release from convox.yml"
RELEASE_ID="$(convox build --id --rack "${RACK_NAME}")"

echo "[${RACK_NAME}] => Migrating the database with ${RELEASE_ID}"
convox run --rack "${RACK_NAME}" --release "${RELEASE_ID}" command run_as_deploy rake db:prepare

echo "[${RACK_NAME}] => Promoting ${RELEASE_ID}"
convox releases promote "${RELEASE_ID}" --rack "${RACK_NAME}" --wait
