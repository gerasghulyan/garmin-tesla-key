#!/bin/sh
# Installs Tesla Key on a Garmin watch over USB (MTP) from macOS, and manages its log.
#
#   tools/watch-usb/install.sh app        copy bin/TeslaKey.prg to GARMIN/APPS
#   tools/watch-usb/install.sh log-get    save GARMIN/APPS/LOGS/TESLAKEY.TXT to ./watch-log.txt
#   tools/watch-usb/install.sh log-reset  replace the log with an empty one (logging stays on)
#   tools/watch-usb/install.sh log-off    delete the log; the app stops logging
#   tools/watch-usb/install.sh list       list the watch's files
#
# Needs libmtp (brew install libmtp). After `app`, unplug the watch: it installs on disconnect.
# While it runs, the script keeps macOS' camera services and Garmin Express closed (they grab
# the watch); they start again on their own afterwards. Logs hold your car's public key, BLE
# name, lock state and the end of its VIN: redact them before sharing.
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
BIN="$HERE/bin"

usage() { sed -n '2,13p' "$0"; exit 2; }

case "${1:-}" in
    app|log-get|log-reset|log-off|list) COMMAND=$1 ;;
    *) usage ;;
esac

TMP=$(mktemp -d)
HOLD=""
trap 'rm -rf "$TMP"; [ -z "$HOLD" ] || kill "$HOLD" 2>/dev/null || true' EXIT

build_tools() {
    mkdir -p "$BIN"
    for tool in mtpcopy mtpls; do
        if [ ! -x "$BIN/$tool" ] || [ "$HERE/$tool.c" -nt "$BIN/$tool" ]; then
            clang -o "$BIN/$tool" "$HERE/$tool.c" $(pkg-config --cflags --libs libmtp)
        fi
    done
}

# Never interrupt a running copy: that jams the watch's MTP service until it is unplugged.
release_watch() {
    ( while true; do
        killall -9 ptpcamerad mscamerad-xpc icdd "Garmin Express" "Garmin Express Service" 2>/dev/null
        sleep 0.2
      done ) &
    HOLD=$!
    sleep 1
}

# Runs a tool, showing its output without libmtp's noise, and fails when the tool fails.
run() {
    status=0
    "$@" > "$TMP/out" 2>&1 || status=$?
    grep -v "association type\|UNKNOWN in libmtp\|Please report\|cached device" "$TMP/out" || true
    return "$status"
}

log_id() { "$BIN/mtpls" 2>/dev/null | awk -F'\t' '$4=="TESLAKEY.TXT"{print $1}'; }

build_tools
release_watch
case "$COMMAND" in
    app)
        cp "$ROOT/bin/TeslaKey.prg" "$TMP/TESLAKEY.PRG"
        run "$BIN/mtpcopy" "$TMP/TESLAKEY.PRG" TESLAKEY.PRG
        ;;
    log-get)
        id=$(log_id)
        [ -n "$id" ] || { echo "no log on the watch"; exit 1; }
        (cd "$TMP" && mtp-getfile "$id" TESLAKEY.TXT >/dev/null 2>&1)
        cp "$TMP/TESLAKEY.TXT" ./watch-log.txt
        echo "saved ./watch-log.txt ($(wc -l < ./watch-log.txt | tr -d ' ') lines)"
        ;;
    log-reset)
        id=$(log_id)
        [ -z "$id" ] || mtp-delfile -n "$id" >/dev/null 2>&1
        printf 'Tesla Key log\n' > "$TMP/TESLAKEY.TXT"
        run "$BIN/mtpcopy" "$TMP/TESLAKEY.TXT" TESLAKEY.TXT LOGS
        ;;
    log-off)
        id=$(log_id)
        if [ -z "$id" ]; then
            echo "logging is already off"
        else
            mtp-delfile -n "$id" >/dev/null 2>&1
            [ -z "$(log_id)" ] && echo "log deleted; logging is off" || { echo "could not delete the log"; exit 1; }
        fi
        ;;
    list) run "$BIN/mtpls" ;;
esac
