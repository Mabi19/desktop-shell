#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
BUILD_DIR=${TMPDIR:-/tmp}/mabi-shell-calendar-scroll
PROTOCOL=/usr/share/wlr-protocols/unstable/wlr-virtual-pointer-unstable-v1.xml
CONFIRM_FILE="$BUILD_DIR/confirmed"

mkdir -p "$BUILD_DIR"
meson compile -C "$ROOT_DIR/build"

wayland-scanner client-header "$PROTOCOL" "$BUILD_DIR/virtual-pointer-protocol.h"
wayland-scanner private-code "$PROTOCOL" "$BUILD_DIR/virtual-pointer-protocol.c"
cc -std=c11 -Wall -Wextra -I"$BUILD_DIR" -o "$BUILD_DIR/virtual-pointer" \
    "$ROOT_DIR/tests/calendar-scroll/virtual-pointer.c" \
    "$BUILD_DIR/virtual-pointer-protocol.c" \
    $(pkg-config --cflags --libs wayland-client) -lm

(
    cd "$BUILD_DIR"
    valac --pkg gtk4 -X -w -X -lm \
        -o "$BUILD_DIR/calendar-scroll-preview" \
        "$ROOT_DIR/shell/side-panel/calendar.vala" \
        "$ROOT_DIR/shell/utils/easing.vala" \
        "$ROOT_DIR/tests/calendar-scroll/calendar-preview.vala"
)

if [[ ${1:-} == "--build-only" ]]; then
    exit 0
fi

PREVIEW_PID=
DRIVER_PID=
cleanup() {
    if [[ -n $DRIVER_PID ]]; then
        kill "$DRIVER_PID" 2>/dev/null || true
    fi
    if [[ -n $PREVIEW_PID ]]; then
        kill "$PREVIEW_PID" 2>/dev/null || true
    fi
}
trap cleanup EXIT

wait_for_marker() {
    local marker=$1
    for _ in {1..50}; do
        if grep -q "$marker" "$BUILD_DIR/preview.log"; then
            return 0
        fi
        if ! kill -0 "$PREVIEW_PID" 2>/dev/null; then
            return 1
        fi
        sleep 0.1
    done
    return 1
}

rm -f "$CONFIRM_FILE"
CALENDAR_STYLES="$ROOT_DIR/build/shell/shell-styles.css" \
    "$BUILD_DIR/calendar-scroll-preview" >"$BUILD_DIR/preview.log" 2>&1 &
PREVIEW_PID=$!

if ! wait_for_marker CALENDAR_PREVIEW_READY; then
    echo 'The preview did not start; no scroll events were emitted.' >&2
    exit 1
fi

CALENDAR_SCROLL_CONFIRM_FILE="$CONFIRM_FILE" \
    "$BUILD_DIR/virtual-pointer" scenario >"$BUILD_DIR/driver.log" 2>&1 &
DRIVER_PID=$!

# The driver centers the pointer and then waits. Do not permit any scrolling
# until GTK confirms that the pointer actually entered the calendar preview.
if ! wait_for_marker CALENDAR_POINTER_ENTER; then
    echo 'The pointer did not enter the preview; no scroll events were emitted.' >&2
    exit 1
fi
touch "$CONFIRM_FILE"

if ! wait "$DRIVER_PID"; then
    cat "$BUILD_DIR/driver.log" >&2
    exit 1
fi
DRIVER_PID=
cat "$BUILD_DIR/driver.log"

printf '\nPreview log: %s\n' "$BUILD_DIR/preview.log"
printf 'The preview remains open; press Escape to close it.\n'
wait "$PREVIEW_PID"
PREVIEW_PID=
