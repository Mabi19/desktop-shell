#define _DEFAULT_SOURCE

#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include <wayland-client.h>
#include "virtual-pointer-protocol.h"

static struct wl_display *display;
static struct zwlr_virtual_pointer_manager_v1 *manager;
static struct zwlr_virtual_pointer_v1 *pointer;
static int use_current_position;

static uint32_t now_ms(void) {
    struct timespec time;
    clock_gettime(CLOCK_MONOTONIC, &time);
    return (uint32_t)(time.tv_sec * 1000 + time.tv_nsec / 1000000);
}

static void registry_global(void *data, struct wl_registry *registry, uint32_t name,
                            const char *interface, uint32_t version) {
    (void)data;
    (void)version;
    if (strcmp(interface, zwlr_virtual_pointer_manager_v1_interface.name) == 0) {
        manager = wl_registry_bind(registry, name, &zwlr_virtual_pointer_manager_v1_interface, 1);
    }
}

static void registry_global_remove(void *data, struct wl_registry *registry, uint32_t name) {
    (void)data;
    (void)registry;
    (void)name;
}

static const struct wl_registry_listener registry_listener = {
    .global = registry_global,
    .global_remove = registry_global_remove,
};

static void frame_and_wait(unsigned interval_ms) {
    zwlr_virtual_pointer_v1_frame(pointer);
    wl_display_flush(display);
    usleep(interval_ms * 1000);
}

static int center_pointer(void) {
    if (use_current_position) {
        // Establish pointer focus without moving the real cursor.
        zwlr_virtual_pointer_v1_motion(pointer, now_ms(), wl_fixed_from_int(0), wl_fixed_from_int(0));
    } else {
        zwlr_virtual_pointer_v1_motion_absolute(pointer, now_ms(), 500, 500, 1000, 1000);
    }
    frame_and_wait(150);

    const char *confirmation_file = getenv("CALENDAR_SCROLL_CONFIRM_FILE");
    if (confirmation_file != NULL) {
        for (int i = 0; i < 50; i++) {
            if (access(confirmation_file, F_OK) == 0) {
                return 0;
            }
            usleep(100000);
        }
        fputs("Preview confirmation timed out; no scroll events were emitted\n", stderr);
        return -1;
    }

    if (use_current_position) {
        fputs("Using the current pointer position. Hover over the calendar, then press Enter: ", stderr);
    } else {
        fputs("The pointer has been centered. Confirm that it is inside the calendar preview, then press Enter: ", stderr);
    }
    char confirmation[8];
    return fgets(confirmation, sizeof(confirmation), stdin) == NULL ? -1 : 0;
}

static void smooth_gesture(double delta, int count) {
    for (int i = 0; i < count; i++) {
        zwlr_virtual_pointer_v1_axis_source(pointer, WL_POINTER_AXIS_SOURCE_FINGER);
        zwlr_virtual_pointer_v1_axis(pointer, now_ms(), WL_POINTER_AXIS_VERTICAL_SCROLL,
                                     wl_fixed_from_double(delta));
        frame_and_wait(16);
    }
    zwlr_virtual_pointer_v1_axis_stop(pointer, now_ms(), WL_POINTER_AXIS_VERTICAL_SCROLL);
    frame_and_wait(350);
}

static void reversing_gesture(void) {
    for (int i = 0; i < 6; i++) {
        double delta = i < 3 ? 5 : -5;
        zwlr_virtual_pointer_v1_axis_source(pointer, WL_POINTER_AXIS_SOURCE_FINGER);
        zwlr_virtual_pointer_v1_axis(pointer, now_ms(), WL_POINTER_AXIS_VERTICAL_SCROLL,
                                     wl_fixed_from_double(delta));
        frame_and_wait(16);
    }
    zwlr_virtual_pointer_v1_axis_stop(pointer, now_ms(), WL_POINTER_AXIS_VERTICAL_SCROLL);
    frame_and_wait(350);
}

static void wheel_steps(int direction, int count) {
    for (int i = 0; i < count; i++) {
        zwlr_virtual_pointer_v1_axis_source(pointer, WL_POINTER_AXIS_SOURCE_WHEEL);
        zwlr_virtual_pointer_v1_axis_discrete(pointer, now_ms(), WL_POINTER_AXIS_VERTICAL_SCROLL,
                                              wl_fixed_from_int(direction), direction);
        frame_and_wait(100);
    }
}

static int run_scenario(void) {
    if (center_pointer() != 0) {
        return 1;
    }

    puts("1. Small gesture: the grid should follow briefly and settle back");
    smooth_gesture(2, 5);
    puts("2. Slow downward drag: the grid should follow continuously before settling");
    smooth_gesture(5, 20);
    puts("3. Long downward drag: the grid may cross multiple months without jumping");
    smooth_gesture(5, 40);
    puts("4. Upward drag: the grid should reverse direction immediately");
    smooth_gesture(-5, 20);
    puts("5. Reversing below a month boundary: the grid should settle back");
    reversing_gesture();
    puts("6. One wheel tick down and one up: selected month should not change overall");
    wheel_steps(1, 1);
    wheel_steps(-1, 1);
    puts("Scenario complete: drag distance and fling velocity determine the final month");
    return 0;
}

static void usage(const char *program) {
    fprintf(stderr,
            "Usage:\n"
            "  %s [--here] scenario\n"
            "  %s smooth up|down [count=12] [delta=5]\n"
            "  %s wheel up|down [count=1]\n",
            program, program, program);
}

int main(int argc, char **argv) {
    if (argc < 2) {
        usage(argv[0]);
        return 2;
    }

    if (strcmp(argv[1], "--here") == 0) {
        use_current_position = 1;
        argv++;
        argc--;
        if (argc < 2) {
            usage(argv[0]);
            return 2;
        }
    }

    display = wl_display_connect(NULL);
    if (display == NULL) {
        fputs("Could not connect to the Wayland display\n", stderr);
        return 1;
    }

    struct wl_registry *registry = wl_display_get_registry(display);
    wl_registry_add_listener(registry, &registry_listener, NULL);
    wl_display_roundtrip(display);
    wl_registry_destroy(registry);

    if (manager == NULL) {
        fputs("The compositor does not support zwlr_virtual_pointer_manager_v1\n", stderr);
        wl_display_disconnect(display);
        return 1;
    }

    pointer = zwlr_virtual_pointer_manager_v1_create_virtual_pointer(manager, NULL);
    wl_display_roundtrip(display);

    int result = 0;
    if (strcmp(argv[1], "scenario") == 0) {
        result = run_scenario();
    } else if (strcmp(argv[1], "smooth") == 0 && argc >= 3) {
        int count = argc >= 4 ? atoi(argv[3]) : 12;
        double delta = argc >= 5 ? atof(argv[4]) : 5;
        int direction = strcmp(argv[2], "up") == 0 ? -1 : 1;
        if (center_pointer() == 0) {
            smooth_gesture(direction * fabs(delta), count);
        } else {
            result = 1;
        }
    } else if (strcmp(argv[1], "wheel") == 0 && argc >= 3) {
        int count = argc >= 4 ? atoi(argv[3]) : 1;
        int direction = strcmp(argv[2], "up") == 0 ? -1 : 1;
        if (center_pointer() == 0) {
            wheel_steps(direction, count);
        } else {
            result = 1;
        }
    } else {
        usage(argv[0]);
        result = 2;
    }

    zwlr_virtual_pointer_v1_destroy(pointer);
    zwlr_virtual_pointer_manager_v1_destroy(manager);
    wl_display_roundtrip(display);
    wl_display_disconnect(display);
    return result;
}
