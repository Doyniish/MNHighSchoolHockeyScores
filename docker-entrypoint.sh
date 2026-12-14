#!/bin/sh
# Runs as root just long enough to make the device-store directory writable
# (Fly.io volumes are mounted owned by root), then drops to the vapor user.
set -e

if [ "$(id -u)" = "0" ]; then
    store_dir="$(dirname "${DEVICE_STORE_PATH:-/app/Storage/devices.json}")"
    mkdir -p "$store_dir"
    chown -R vapor:vapor "$store_dir"
    exec setpriv --reuid=vapor --regid=vapor --init-groups ./HockeyScoresAPI "$@"
fi

exec ./HockeyScoresAPI "$@"
