#!/usr/bin/env bash
# Writes /etc/cron.d/docspring, which runs DocSpring's hourly, daily and weekly tasks with `docker compose run`.
# Each release decides what these run, so this file never needs to change. Run it again after moving this directory.
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
CRON_FILE="${CRON_FILE:-/etc/cron.d/docspring}"
LOG_FILE="${LOG_FILE:-/var/log/docspring-tasks.log}"
RUN_AS="${RUN_AS:-$(stat -c '%U' "$DIR/compose.yaml" 2> /dev/null || stat -f '%Su' "$DIR/compose.yaml")}"
DOCKER="$(command -v docker)"

if [ "$(id -u)" -ne 0 ]; then
  echo "ERROR: run this with sudo: it writes ${CRON_FILE}" >&2
  exit 1
fi
if [ ! -d "$(dirname "$CRON_FILE")" ]; then
  echo "ERROR: $(dirname "$CRON_FILE") doesn't exist. Install cron, or run the three tasks from your own scheduler:" >&2
  echo "  docker compose run --rm tasks run_as_deploy rake timers:hourly   (every hour)" >&2
  echo "  docker compose run --rm tasks run_as_deploy rake timers:daily    (once a day)" >&2
  echo "  docker compose run --rm tasks run_as_deploy rake timers:weekly   (once a week)" >&2
  exit 1
fi

touch "$LOG_FILE"
chown "$RUN_AS" "$LOG_FILE"

task() {
  printf '%s %s cd %q && %q compose run --rm tasks run_as_deploy rake timers:%s >> %q 2>&1\n' \
    "$1" "$RUN_AS" "$DIR" "$DOCKER" "$2" "$LOG_FILE"
}

{
  echo "# DocSpring Enterprise scheduled tasks, written by ${DIR}/install-schedule.sh. Times are the server's."
  echo "SHELL=/bin/bash"
  task '15 * * * *' hourly
  task '0 3 * * *' daily
  task '0 4 * * 0' weekly
} > "$CRON_FILE"
chmod 644 "$CRON_FILE"

echo "Wrote ${CRON_FILE} (runs as ${RUN_AS}, logs to ${LOG_FILE}):"
cat "$CRON_FILE"
