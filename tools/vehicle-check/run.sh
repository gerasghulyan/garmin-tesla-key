#!/bin/sh
# Verifies the watch app's protocol messages with Tesla's vehicle-command code
# acting as the car. Prints the vehicle responses used by source/Tests.mc.
#
# Usage: tools/vehicle-check/run.sh
# Optional overrides (hex): WATCHKEY_REQUEST, WATCHKEY_HANDSHAKE, WATCHKEY_ADD_KEY
set -eu

COMMIT=0a582da430c4aca6d397fb6cbed5b4d6bb380125
HERE=$(cd "$(dirname "$0")" && pwd)
CACHE=${TMPDIR:-/tmp}/watchkey-vehicle-command

if [ ! -d "$CACHE/.git" ]; then
    git clone --quiet https://github.com/teslamotors/vehicle-command.git "$CACHE"
fi
git -C "$CACHE" fetch --quiet origin "$COMMIT"
git -C "$CACHE" checkout --quiet "$COMMIT"

cp "$HERE/watchkey_check_test.go" "$CACHE/internal/authentication/watchkey_check_test.go"
cd "$CACHE"
go test -count=1 -v -run 'TestWatchKey' ./internal/authentication/
