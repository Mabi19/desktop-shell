# Calendar scroll test harness

This harness tests the calendar through real Wayland input events on Hyprland. It uses `zwlr_virtual_pointer_v1` to emit touchpad-style smooth scrolling with `WL_POINTER_AXIS_SOURCE_FINGER`; it does not require physical touchpad hardware.

The calendar accumulates smooth deltas until they reach 40 surface pixels, or 3 fractional wheel units on backends that use those units. It then changes exactly one month. Further deltas from that gesture are ignored until `scroll-end`, preventing the remainder or kinetic tail from repeatedly interrupting the animation. Discrete wheel events retain their original one-event/one-month behavior.

## Run

From the repository root:

```sh
tests/calendar-scroll/run.sh
```

Use `tests/calendar-scroll/run.sh --build-only` to compile the tools without opening the preview or emitting input.

The script builds the shell, a standalone calendar preview, and the virtual-pointer driver in `/tmp/mabi-shell-calendar-scroll`. It then opens a fullscreen preview and runs the sequence below.

For safety, the driver centers the pointer and waits until GTK confirms that the pointer entered the preview. If that confirmation does not arrive, it exits **without emitting any scroll events**. Keep the pointer still while the scenario is running.

1. A sub-threshold smooth gesture, which should not change the month.
2. A downward smooth gesture, which should advance exactly one month.
3. A long downward gesture, which should still advance only one month.
4. An upward smooth gesture, which should go back one month.
5. A gesture that reverses below the threshold, which should not change the month.
6. One discrete wheel tick in each direction.

The net change should be **one month forward**. The current selection is displayed in the preview and written to `/tmp/mabi-shell-calendar-scroll/preview.log`, together with the scroll units and deltas observed by GTK.

Press **Escape** to close the preview. To close it automatically after a timeout:

```sh
CALENDAR_PREVIEW_TIMEOUT=8000 tests/calendar-scroll/run.sh
```

## Custom gestures

After `run.sh` has built the tools, start the preview with:

```sh
CALENDAR_STYLES="$PWD/build/shell/shell-styles.css" \
  /tmp/mabi-shell-calendar-scroll/calendar-scroll-preview
```

Then emit custom input from another terminal. Each command centers the pointer and waits for you to confirm that it is inside the preview before emitting scroll events:

```sh
# One smooth gesture: direction, event count, delta per event
/tmp/mabi-shell-calendar-scroll/virtual-pointer --here smooth down 12 5
/tmp/mabi-shell-calendar-scroll/virtual-pointer --here smooth up 12 5

# Sub-threshold and long gestures
/tmp/mabi-shell-calendar-scroll/virtual-pointer --here smooth down 5 2
/tmp/mabi-shell-calendar-scroll/virtual-pointer --here smooth down 30 5

# Discrete wheel events
/tmp/mabi-shell-calendar-scroll/virtual-pointer --here wheel down 3
/tmp/mabi-shell-calendar-scroll/virtual-pointer --here wheel up 3
```

`--here` sends a zero-distance motion event to establish focus and then emits scrolling at the current pointer position; it does not move the cursor. Hover over either the preview or the real side-panel calendar before pressing Enter. Without `--here`, commands retain the old output-center positioning behavior.
