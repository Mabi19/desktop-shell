[CCode(cname = "nl_langinfo", cheader_filename = "langinfo.h")]
private extern unowned char* nl_langinfo(int item);

[CCode(cname = "_NL_TIME_FIRST_WEEKDAY", cheader_filename = "langinfo.h")]
private extern const int NL_TIME_FIRST_WEEKDAY;

[CCode(cname = "_NL_TIME_WEEK_1STDAY", cheader_filename = "langinfo.h")]
private extern const int NL_TIME_WEEK_1STDAY;

private const int DAYS_IN_WEEK = 7;
private const int WEEKS_SHOWN = 6;

private static DateTime month_start(DateTime date) {
    return new DateTime.local(date.get_year(), date.get_month(), 1, 0, 0, 0);
}

private static int month_index(DateTime date) {
    return date.get_year() * 12 + date.get_month() - 1;
}

private static int months_between(DateTime start, DateTime end) {
    return month_index(end) - month_index(start);
}

private static bool same_day(DateTime first, DateTime second) {
    return first.get_year() == second.get_year()
           && first.get_day_of_year() == second.get_day_of_year();
}

private static bool same_month(DateTime first, DateTime second) {
    return first.get_year() == second.get_year()
           && first.get_month() == second.get_month();
}

private static DateTime grid_start(DateTime month, int week_start) {
    int first_weekday = month.get_day_of_week() % DAYS_IN_WEEK;
    int leading_days = (first_weekday - week_start + DAYS_IN_WEEK) % DAYS_IN_WEEK;
    return month.add_days(-leading_days);
}

private static int weeks_between(DateTime start, DateTime end) {
    // Calendar days, rather than elapsed 24-hour periods, keep this correct
    // when the interval crosses a daylight-saving-time transition.
    var start_date = GLib.Date();
    start_date.set_dmy((GLib.DateDay)start.get_day_of_month(), start.get_month(), (GLib.DateYear)start.get_year());
    var end_date = GLib.Date();
    end_date.set_dmy((GLib.DateDay)end.get_day_of_month(), end.get_month(), (GLib.DateYear)end.get_year());
    return (int)((int64)end_date.get_julian() - (int64)start_date.get_julian()) / DAYS_IN_WEEK;
}

/**
 * A helper widget to display an arbitrary calendar grid.
 * Supports varying row counts because animations don't always
 * shift 6 rows at once.
 */
class CalendarDayGrid : Gtk.Grid {
    private DateTime _displayed_month;
    public DateTime displayed_month {
        get { return _displayed_month; }
        construct { _displayed_month = value; }
    }

    private DateTime _selected_date;
    public DateTime selected_date {
        get { return _selected_date; }
        construct { _selected_date = value; }
    }

    private DateTime _start_date;
    public DateTime start_date {
        get { return _start_date; }
        construct { _start_date = value; }
    }
    public int row_count { get; construct; }

    private Gtk.Button[] day_buttons;
    private DateTime[] day_dates;

    public signal void day_activated(DateTime date);

    public CalendarDayGrid(DateTime displayed_month, DateTime selected_date, DateTime start_date, int row_count) {
        Object(
            displayed_month: displayed_month,
            selected_date: selected_date,
            start_date: start_date,
            row_count: row_count
            );
    }

    construct {
        column_homogeneous = true;
        row_homogeneous = true;
        hexpand = true;
        add_css_class("day-grid");

        int day_count = row_count * DAYS_IN_WEEK;
        day_buttons = new Gtk.Button[day_count];
        day_dates = new DateTime[day_count];

        var date = start_date;
        for (int i = 0; i < day_count; i++) {
            day_dates[i] = date;

            var button = new Gtk.Button.with_label(date.get_day_of_month().to_string());
            button.can_focus = false;
            button.focus_on_click = false;
            button.hexpand = true;
            button.clicked.connect(handle_day_clicked);
            day_buttons[i] = button;
            attach(button, i % DAYS_IN_WEEK, i / DAYS_IN_WEEK);

            date = date.add_days(1);
        }

        set_context(displayed_month, selected_date);
        // Install transitions only after the initial state classes are in place.
        foreach (var button in day_buttons) {
            button.add_css_class("day");
        }
    }

    public void reset(DateTime date, DateTime month, DateTime selected) {
        add_css_class("recycling");
        _start_date = date;
        var current_date = date;
        for (int i = 0; i < day_dates.length; i++) {
            day_dates[i] = current_date;
            day_buttons[i].label = current_date.get_day_of_month().to_string();
            current_date = current_date.add_days(1);
        }
        set_context(month, selected);
    }

    public void set_context(DateTime month, DateTime selected) {
        _displayed_month = month;
        _selected_date = selected;
        var today = new DateTime.now_local();

        for (int i = 0; i < day_buttons.length; i++) {
            var date = day_dates[i];
            var button = day_buttons[i];

            if (same_day(date, selected)) {
                button.add_css_class("selected");
            } else {
                button.remove_css_class("selected");
            }

            if (same_day(date, today)) {
                button.add_css_class("today");
            } else {
                button.remove_css_class("today");
            }

            if (same_month(date, month)) {
                button.remove_css_class("other-month");
            } else {
                button.add_css_class("other-month");
            }
        }
    }

    private void handle_day_clicked(Gtk.Button button) {
        for (int i = 0; i < day_buttons.length; i++) {
            if (day_buttons[i] == button) {
                day_activated(day_dates[i]);
                break;
            }
        }
    }
}

enum CalendarAnimationState {
    IDLE,
    TIMED,
    DRAGGING,
    SPRING,
}

/**
 * Displays six rows of a CalendarDayGrid and animates between month views.
 * Offsets are expressed in rows: positive offsets move the grid upwards.
 */
class CalendarGridAnimator : Gtk.Widget {
    private const int VISIBLE_ROWS = WEEKS_SHOWN;
    private const int DRAG_ROWS = 3 * VISIBLE_ROWS;
    private const int RECYCLE_ROWS = VISIBLE_ROWS;
    private const int BUFFER_ROWS = 3;
    private const double ANIMATION_DURATION = 0.2;
    private const double SPRING_OMEGA = 18;
    private const double DRAG_SCROLL_SPEED = 1.5;
    private const double MONTH_CHANGE_HYSTERESIS = 0.2;

    public int week_start { get; construct; }

    private CalendarAnimationState state = CalendarAnimationState.IDLE;
    private CalendarDayGrid? primary;
    private CalendarDayGrid? secondary;
    private CalendarDayGrid? settled_view;

    private float primary_offset;
    private float primary_start;
    private float primary_end;
    private float secondary_start;
    private float secondary_end;

    private bool target_pending;
    private int64 animation_start;
    private uint animation_tick_id;

    private double velocity;
    private double spring_displacement;
    private double spring_coefficient;
    private int64 last_drag_time;
    private DateTime drag_anchor_date;

    public signal void day_activated(DateTime date);
    public signal void date_changed(DateTime date);

    public CalendarGridAnimator(int week_start) {
        Object(week_start: week_start);
    }

    construct {
        // Off-screen strip rows must not draw or receive input over the header.
        overflow = Gtk.Overflow.HIDDEN;
    }

    private CalendarDayGrid create_grid(DateTime month, DateTime selected, DateTime start_date, int row_count) {
        var grid = new CalendarDayGrid(month, selected, start_date, row_count);
        grid.day_activated.connect(handle_day_activated);
        return grid;
    }

    private CalendarDayGrid create_month_grid(DateTime month, DateTime selected) {
        return create_grid(month, selected, grid_start(month, week_start), WEEKS_SHOWN);
    }

    public void set_content(DateTime month, DateTime selected) {
        settle_animation();
        detach_primary();

        primary = create_month_grid(month, selected);
        primary.set_parent(this);
        primary_start = 0;
        primary_end = 0;
        primary_offset = 0;
        target_pending = false;
        queue_resize();
    }

    public void animate_to(DateTime previous_month, DateTime previous_date, DateTime month, DateTime selected) {
        int month_difference = months_between(previous_month, month);
        if (month_difference == 0) {
            settle_animation();
            if (primary != null) {
                primary.set_context(month, selected);
            }
            return;
        }

        if (month_difference == 1 || month_difference == -1) {
            animate_strip(previous_month, previous_date, month, selected, month_difference);
        } else {
            animate_replace(month, selected, month_difference > 0 ? 1 : -1);
        }
    }

    private void animate_strip(DateTime previous_month, DateTime previous_date, DateTime month, DateTime selected, int direction) {
        settle_animation();
        detach_primary();

        var earlier_month = direction == 1 ? previous_month : month;
        int row_shift = weeks_between(
            grid_start(earlier_month, week_start),
            grid_start(earlier_month.add_months(1), week_start)
            );

        primary = create_grid(
            previous_month,
            previous_date,
            grid_start(earlier_month, week_start),
            row_shift + WEEKS_SHOWN
            );
        primary.set_parent(this);
        primary_start = direction == 1 ? 0 : row_shift;
        primary_end = direction == 1 ? row_shift : 0;
        primary_offset = primary_start;

        settled_view = create_month_grid(month, selected);
        target_pending = true;
        state = CalendarAnimationState.TIMED;
        begin_animation();
    }

    private void animate_replace(DateTime month, DateTime selected, int direction) {
        settle_animation();

        secondary = primary;
        secondary_start = primary_offset;
        secondary_end = secondary_start + direction * VISIBLE_ROWS;

        primary = create_month_grid(month, selected);
        primary.set_parent(this);
        primary_start = -direction * VISIBLE_ROWS;
        primary_end = 0;
        primary_offset = primary_start;
        target_pending = false;
        state = CalendarAnimationState.TIMED;
        begin_animation();
    }

    public void begin_drag(DateTime month, DateTime selected) {
        // One begin call per scroll event is harmless while actively dragging.
        if (state == CalendarAnimationState.DRAGGING) {
            return;
        }

        double preserved_velocity = state == CalendarAnimationState.SPRING ? velocity : 0;
        if (state == CalendarAnimationState.SPRING) {
            stop_animation_tick();
        } else {
            settle_animation();
            detach_primary();

            // Six rows before and after the viewport leave room to recycle in
            // six-row increments without rebuilding the strip during a drag.
            primary = create_grid(
                month,
                selected,
                grid_start(month, week_start).add_days(-RECYCLE_ROWS * DAYS_IN_WEEK),
                DRAG_ROWS
                );
            primary.set_parent(this);
            primary_offset = VISIBLE_ROWS;
            settled_view = create_month_grid(month, selected);
        }

        state = CalendarAnimationState.DRAGGING;
        target_pending = false;
        primary_start = primary_offset;
        primary_end = primary_offset;
        animation_start = 0;
        drag_anchor_date = selected;
        velocity = preserved_velocity;
        last_drag_time = 0;
        queue_allocate();
    }

    public void drag_by_pixels(double pixels) {
        if (state != CalendarAnimationState.DRAGGING || primary == null || get_height() == 0) {
            return;
        }

        double row_height = (double)get_height() / VISIBLE_ROWS;
        double delta_rows = pixels * DRAG_SCROLL_SPEED / row_height;
        int64 now = get_monotonic_time();
        if (last_drag_time != 0) {
            double elapsed = (now - last_drag_time) / 1000000.0;
            if (elapsed > 0 && elapsed < 0.1) {
                double instantaneous_velocity = delta_rows / elapsed;
                velocity = velocity * 0.7 + instantaneous_velocity * 0.3;
            } else if (elapsed >= 0.1) {
                velocity = 0;
            }
        }
        last_drag_time = now;

        primary_offset += (float)delta_rows;
        normalize_drag_strip();
        queue_allocate();
        set_drag_month(nearest_drag_month(primary_offset, true));
    }

    public void end_drag() {
        if (state != CalendarAnimationState.DRAGGING || primary == null) {
            return;
        }

        if (last_drag_time != 0 && get_monotonic_time() - last_drag_time >= 100000) {
            velocity = 0;
        }

        // Include a short fling projection when choosing the destination, but
        // let the critically damped spring handle the actual remaining motion.
        double projected_offset = primary_offset + velocity * 0.12;
        var target_month = nearest_drag_month(projected_offset);
        set_drag_month(target_month);

        primary_start = primary_offset;
        primary_end = drag_month_row(target_month);
        spring_displacement = primary_start - primary_end;
        spring_coefficient = velocity + SPRING_OMEGA * spring_displacement;

        var settings = Gtk.Settings.get_default();
        if (settings != null && !settings.gtk_enable_animations) {
            primary_offset = primary_end;
            finish_animation();
            return;
        }

        state = CalendarAnimationState.SPRING;
        animation_start = 0;
        animation_tick_id = add_tick_callback(animation_tick);
        queue_allocate();
    }

    private void set_drag_month(DateTime month) {
        if (primary == null || same_month(month, primary.displayed_month)) {
            return;
        }

        // Always calculate from the gesture's original date so month-end
        // clamping does not accumulate while crossing several months.
        var selected = drag_anchor_date.add_months(months_between(month_start(drag_anchor_date), month));
        primary.set_context(month, selected);
        if (settled_view != null) {
            settled_view.reset(grid_start(month, week_start), month, selected);
        }
        date_changed(selected);
    }

    private void normalize_drag_strip() {
        // Keep three buffer rows on either side of the six-row viewport. The
        // buttons are recycled in six-week increments, so dragging is unbounded.
        // Rebase motion endpoints with the viewport to preserve spring motion.
        while (primary_offset < BUFFER_ROWS) {
            primary.reset(
                primary.start_date.add_days(-RECYCLE_ROWS * DAYS_IN_WEEK),
                primary.displayed_month,
                primary.selected_date
                );
            primary_offset += RECYCLE_ROWS;
            primary_start += RECYCLE_ROWS;
            primary_end += RECYCLE_ROWS;
        }
        while (primary_offset > DRAG_ROWS - VISIBLE_ROWS - BUFFER_ROWS) {
            primary.reset(
                primary.start_date.add_days(RECYCLE_ROWS * DAYS_IN_WEEK),
                primary.displayed_month,
                primary.selected_date
                );
            primary_offset -= RECYCLE_ROWS;
            primary_start -= RECYCLE_ROWS;
            primary_end -= RECYCLE_ROWS;
        }
    }

    private DateTime nearest_drag_month(double offset, bool hysteresis = false) {
        DateTime current_month = primary.displayed_month;
        // The nearest grid start belongs to the month containing the nearest
        // row's date or one of its neighbors. This remains unbounded even if a
        // single delta or fling projection crosses many months.
        var row_date = primary.start_date.add_days((int)Math.round(offset) * DAYS_IN_WEEK);
        var approximate_month = month_start(row_date);
        DateTime nearest = current_month;
        double nearest_distance = double.MAX;
        for (int difference = -1; difference <= 1; difference++) {
            var candidate = approximate_month.add_months(difference);
            double distance = (drag_month_row(candidate) - offset).abs();
            if (distance < nearest_distance) {
                nearest = candidate;
                nearest_distance = distance;
            }
        }

        if (hysteresis) {
            double current_distance = (drag_month_row(current_month) - offset).abs();
            // Small touchpad direction fluctuations should not repeatedly
            // crossfade the month styling around the exact midpoint.
            if (current_distance <= nearest_distance + MONTH_CHANGE_HYSTERESIS) {
                return current_month;
            }
        }
        return nearest;
    }

    private int drag_month_row(DateTime month) {
        return weeks_between(primary.start_date, grid_start(month, week_start));
    }

    private void detach_primary() {
        if (primary != null) {
            primary.unparent();
            primary = null;
        }
    }

    private void begin_animation() {
        var settings = Gtk.Settings.get_default();
        if (settings != null && !settings.gtk_enable_animations) {
            finish_animation();
            return;
        }

        animation_start = 0;
        animation_tick_id = add_tick_callback(animation_tick);
        queue_allocate();
    }

    private bool animation_tick(Gtk.Widget widget, Gdk.FrameClock frame_clock) {
        if (animation_start == 0) {
            // Timed strips render one frame with the old context before changing
            // CSS classes. Springs also use this as their integration epoch.
            animation_start = frame_clock.get_frame_time();
            return Source.CONTINUE;
        }

        double elapsed = (frame_clock.get_frame_time() - animation_start) / 1000000.0;
        if (state == CalendarAnimationState.SPRING) {
            double decay = Math.exp(-SPRING_OMEGA * elapsed);
            double transient = (spring_displacement + spring_coefficient * elapsed) * decay;
            primary_offset = (float)(primary_end + transient);
            velocity = (spring_coefficient - SPRING_OMEGA * (spring_displacement + spring_coefficient * elapsed)) * decay;
            normalize_drag_strip();

            bool settled = (primary_offset - primary_end).abs() < 0.001 && velocity.abs() < 0.01;
            if (!((settled && elapsed > 0.05) || elapsed >= 1.5)) {
                queue_allocate();
                return Source.CONTINUE;
            }
        } else {
            apply_target_context();
            float progress = ((float)(elapsed / ANIMATION_DURATION)).clamp(0, 1);
            float eased_progress = Easing.ease_out_cubic(progress);
            primary_offset = primary_start + (primary_end - primary_start) * eased_progress;
            if (progress < 1) {
                queue_allocate();
                return Source.CONTINUE;
            }
        }

        primary_offset = primary_end;
        animation_tick_id = 0;
        finish_animation();
        return Source.REMOVE;
    }

    private void stop_animation_tick() {
        if (animation_tick_id != 0) {
            remove_tick_callback(animation_tick_id);
            animation_tick_id = 0;
        }
    }

    private void settle_animation() {
        stop_animation_tick();
        finish_animation();
    }

    private void finish_animation() {
        apply_target_context();
        primary_offset = primary_end;
        velocity = 0;

        if (settled_view != null) {
            // Do not leave the resting calendar on a fractional strip transform.
            // Besides being unnecessary after the animation, it can leave faint
            // row artifacts at the viewport edge on subsequent redraws.
            detach_primary();
            primary = settled_view;
            settled_view = null;
            primary.set_parent(this);
            primary_start = 0;
            primary_end = 0;
            primary_offset = 0;
        }

        if (secondary != null) {
            secondary.unparent();
            secondary = null;
        }

        state = CalendarAnimationState.IDLE;
        target_pending = false;
        animation_start = 0;
        queue_allocate();
    }

    private void apply_target_context() {
        if (target_pending && primary != null && settled_view != null) {
            primary.set_context(settled_view.displayed_month, settled_view.selected_date);
            target_pending = false;
        }
    }

    private void measure_child(CalendarDayGrid child, Gtk.Orientation orientation, int for_size, out int minimum, out int natural) {
        child.measure(orientation, for_size, out minimum, out natural, null, null);
        if (orientation == Gtk.Orientation.VERTICAL) {
            minimum = minimum * VISIBLE_ROWS / child.row_count;
            natural = natural * VISIBLE_ROWS / child.row_count;
        }
    }

    public override void measure(Gtk.Orientation orientation, int for_size, out int minimum, out int natural, out int minimum_baseline, out int natural_baseline) {
        minimum = 0;
        natural = 0;
        minimum_baseline = -1;
        natural_baseline = -1;

        if (primary != null) {
            measure_child(primary, orientation, for_size, out minimum, out natural);
        }

        if (secondary != null) {
            int secondary_minimum;
            int secondary_natural;
            measure_child(secondary, orientation, for_size, out secondary_minimum, out secondary_natural);
            minimum = int.max(minimum, secondary_minimum);
            natural = int.max(natural, secondary_natural);
        }
    }

    public override void size_allocate(int width, int height, int baseline) {
        if (secondary != null) {
            float progress = (primary_offset - primary_start) / (primary_end - primary_start);
            float secondary_offset = secondary_start + (secondary_end - secondary_start) * progress;
            allocate_child(secondary, secondary_offset, width, height);
            secondary.remove_css_class("recycling");
        }

        if (primary != null) {
            allocate_child(primary, primary_offset, width, height);
            // Recycling suppression only applies to the style update caused by
            // changing the grid's dates, not to ordinary drag-month changes.
            primary.remove_css_class("recycling");
        }
    }

    private void allocate_child(CalendarDayGrid child, float offset, int width, int height) {
        float row_height = (float)height / VISIBLE_ROWS;
        int child_height = (int)Math.ceil(row_height * child.row_count);
        var transform = new Gsk.Transform().translate(Graphene.Point() {
            x = 0,
            y = -offset * row_height
        });
        child.allocate(width, child_height, -1, transform);
    }

    public override void snapshot(Gtk.Snapshot snapshot) {
        var bounds = Graphene.Rect() {
            origin = { 0, 0 },
            size = { get_width(), get_height() }
        };
        snapshot.push_clip(bounds);

        if (secondary != null) {
            snapshot_child(secondary, snapshot);
        }
        if (primary != null) {
            snapshot_child(primary, snapshot);
        }

        snapshot.pop();
    }

    private void handle_day_activated(DateTime date) {
        day_activated(date);
    }

    public override void dispose() {
        stop_animation_tick();
        detach_primary();
        if (secondary != null) {
            secondary.unparent();
            secondary = null;
        }
        settled_view = null;
        base.dispose();
    }
}

class CompactCalendar : Gtk.Box {
    private const double SCROLL_WHEEL_PIXELS = 15;

    public DateTime selected_date { get; private set; }

    private bool has_selected_date;
    private Gtk.Stack month_stack;
    private Gtk.Label year_label;
    private CalendarGridAnimator grid_animator;

    static construct {
        set_css_name("calendar");
    }

    construct {
        orientation = Gtk.Orientation.VERTICAL;
        spacing = 0;
        overflow = HIDDEN;
        add_css_class("calendar");

        var header = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 0);
        header.add_css_class("header");

        var month_navigation = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 2);
        // make space between the month and year
        month_navigation.hexpand = true;
        month_navigation.halign = START;

        var previous_month = create_navigation_button("pan-start-symbolic", "Previous month");
        previous_month.clicked.connect(handle_previous_month);
        month_navigation.append(previous_month);

        month_stack = new Gtk.Stack();
        month_stack.add_css_class("month");
        for (int month = 1; month <= 12; month++) {
            var date = new DateTime.local(2024, month, 1, 0, 0, 0);
            var label = new Gtk.Label(date.format("%OB"));
            label.xalign = 0.5f;
            month_stack.add_named(label, month.to_string());
        }
        month_navigation.append(month_stack);

        var next_month = create_navigation_button("pan-end-symbolic", "Next month");
        next_month.clicked.connect(handle_next_month);
        month_navigation.append(next_month);
        header.append(month_navigation);

        var year_navigation = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 2);
        var previous_year = create_navigation_button("pan-start-symbolic", "Previous year");
        previous_year.clicked.connect(handle_previous_year);
        year_navigation.append(previous_year);

        year_label = new Gtk.Label(null);
        year_label.width_chars = 4;
        year_label.xalign = 0.5f;
        year_navigation.append(year_label);

        var next_year = create_navigation_button("pan-end-symbolic", "Next year");
        next_year.clicked.connect(handle_next_year);
        year_navigation.append(next_year);
        header.append(year_navigation);
        append(header);

        var separator = new Gtk.Separator(HORIZONTAL);
        separator.margin_top = 4;
        separator.margin_start = 2;
        separator.margin_end = 2;
        append(separator);

        int week_start = get_locale_week_start();
        var weekday_grid = new Gtk.Grid();
        weekday_grid.column_homogeneous = true;
        weekday_grid.add_css_class("weekday-grid");

        var sunday = new DateTime.local(2024, 1, 7, 0, 0, 0);
        for (int column = 0; column < DAYS_IN_WEEK; column++) {
            var weekday = sunday.add_days((week_start + column) % DAYS_IN_WEEK);
            var label = new Gtk.Label(weekday.format("%a"));
            label.add_css_class("weekday");
            label.xalign = 0.5f;
            label.hexpand = true;
            weekday_grid.attach(label, column, 0);
        }
        append(weekday_grid);

        grid_animator = new CalendarGridAnimator(week_start);
        grid_animator.add_css_class("animation-bin");
        grid_animator.day_activated.connect(handle_day_activated);
        grid_animator.date_changed.connect(handle_animator_date_changed);
        append(grid_animator);

        var scroll_controller = new Gtk.EventControllerScroll(Gtk.EventControllerScrollFlags.VERTICAL);
        scroll_controller.scroll.connect(handle_scroll);
        scroll_controller.scroll_end.connect(handle_scroll_end);
        add_controller(scroll_controller);

        set_date(new DateTime.now_local());
    }

    private static int get_locale_week_start() {
        // This follows glibc's locale conventions, including locales where
        // Sunday is not the origin used to calculate the first weekday.
        int first_weekday = nl_langinfo(NL_TIME_FIRST_WEEKDAY)[0];
        // WEEK_1STDAY is encoded in the pointer value itself, not stored at
        // the address returned by nl_langinfo().
        uintptr week_origin = (uintptr)nl_langinfo(NL_TIME_WEEK_1STDAY);

        int week_first_day;
        // These are YYYYMMDD reference dates from glibc's locale data.
        if (week_origin == 19971130) {
            week_first_day = 0; // 1997-11-30 was a Sunday
        } else if (week_origin == 19971201) {
            week_first_day = 1; // 1997-12-01 was a Monday
        } else {
            warning("Unknown locale week origin: %d", (int)week_origin);
            week_first_day = 0;
        }

        return (week_first_day + first_weekday - 1) % DAYS_IN_WEEK;
    }

    private Gtk.Button create_navigation_button(string icon_name, string tooltip) {
        var button = new Gtk.Button.from_icon_name(icon_name);
        button.add_css_class("flat");
        button.add_css_class("navigation");
        button.can_focus = false;
        button.focus_on_click = false;
        button.tooltip_text = tooltip;
        return button;
    }

    public void set_date(DateTime date, bool animate = true) {
        if (has_selected_date && animate && same_day(selected_date, date)) {
            return;
        }

        if (!has_selected_date || !animate) {
            selected_date = date;
            has_selected_date = true;
            update_header();
            grid_animator.set_content(month_start(date), date);
            return;
        }

        var previous_date = selected_date;
        selected_date = date;
        update_header();
        grid_animator.animate_to(month_start(previous_date), previous_date, month_start(date), date);
    }

    private void update_header() {
        month_stack.visible_child_name = selected_date.get_month().to_string();
        year_label.label = selected_date.format("%Y");
    }

    private void handle_previous_month() {
        set_date(selected_date.add_months(-1));
    }

    private void handle_next_month() {
        set_date(selected_date.add_months(1));
    }

    private void handle_previous_year() {
        set_date(selected_date.add_years(-1));
    }

    private void handle_next_year() {
        set_date(selected_date.add_years(1));
    }

    private bool handle_scroll(Gtk.EventControllerScroll controller, double dx, double dy) {
        bool smooth = controller.get_unit() == Gdk.ScrollUnit.SURFACE;
        var event = controller.get_current_event();
        if (event is Gdk.ScrollEvent) {
            smooth = ((Gdk.ScrollEvent)event).get_direction() == Gdk.ScrollDirection.SMOOTH;
        }

        if (!smooth) {
            if (dy < 0) {
                handle_previous_month();
            } else if (dy > 0) {
                handle_next_month();
            }
            return true;
        }

        grid_animator.begin_drag(month_start(selected_date), selected_date);
        // Smooth wheel events, such as tablet wheels, still use click units.
        double pixels = controller.get_unit() == Gdk.ScrollUnit.WHEEL ? dy * SCROLL_WHEEL_PIXELS : dy;
        grid_animator.drag_by_pixels(pixels);
        return true;
    }

    private void handle_scroll_end() {
        grid_animator.end_drag();
    }

    private void handle_animator_date_changed(DateTime date) {
        selected_date = date;
        update_header();
    }

    private void handle_day_activated(DateTime date) {
        set_date(date);
    }
}
