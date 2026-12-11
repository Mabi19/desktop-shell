[CCode(cname = "nl_langinfo", cheader_filename = "langinfo.h")]
private extern unowned char* nl_langinfo(int item);

[CCode(cname = "_NL_TIME_FIRST_WEEKDAY", cheader_filename = "langinfo.h")]
private extern const int NL_TIME_FIRST_WEEKDAY;

[CCode(cname = "_NL_TIME_WEEK_1STDAY", cheader_filename = "langinfo.h")]
private extern const int NL_TIME_WEEK_1STDAY;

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

        int day_count = row_count * 7;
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
            attach(button, i % 7, i / 7);

            date = date.add_days(1);
        }

        set_context(displayed_month, selected_date);
    }

    public void update_start_date(DateTime date) {
        add_css_class("recycling");
        _start_date = date;
        var current_date = date;
        for (int i = 0; i < day_dates.length; i++) {
            day_dates[i] = current_date;
            day_buttons[i].label = current_date.get_day_of_month().to_string();
            current_date = current_date.add_days(1);
        }
        set_context(displayed_month, selected_date);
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

            if (date.get_year() == month.get_year() && date.get_month() == month.get_month()) {
                button.remove_css_class("other-month");
            } else {
                button.add_css_class("other-month");
            }

            // Add the state classes before installing transitions on new buttons.
            button.add_css_class("day");
        }
    }

    private static bool same_day(DateTime first, DateTime second) {
        return first.get_year() == second.get_year()
               && first.get_day_of_year() == second.get_day_of_year();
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

/**
 * Displays six rows of a CalendarDayGrid and animates between month views.
 * Offsets are expressed in rows: positive offsets move the grid upwards.
 */
class CalendarGridAnimator : Gtk.Widget {
    private const int VISIBLE_ROWS = 6;
    public const int DRAG_ROWS = 18;
    private const float ANIMATION_DURATION = 0.2f;
    private const float SPRING_OMEGA = 18;
    private const double DRAG_SCROLL_SPEED = 1.5;
    private const double MONTH_CHANGE_HYSTERESIS = 0.2;

    private CalendarDayGrid? primary;
    private int primary_rows = VISIBLE_ROWS;
    private float primary_offset;
    private float primary_start;
    private float primary_end;

    private CalendarDayGrid? secondary;
    private int secondary_rows = VISIBLE_ROWS;
    private float secondary_start;
    private float secondary_end;

    private DateTime? target_month;
    private DateTime? target_date;
    private bool target_pending;
    private CalendarDayGrid? settled_view;

    private int64 animation_start;
    private uint animation_tick_id;

    private bool drag_active;
    private bool spring_active;
    private bool drag_snap_to_target;
    public bool drag_strip_active {
        get { return drag_active; }
    }
    private int drag_week_start;
    private DateTime drag_month;
    private DateTime drag_selected_date;
    private double drag_velocity;
    private int64 last_drag_time;
    private double spring_start_offset;
    private double spring_target_offset;
    private double spring_initial_velocity;
    private double spring_velocity;
    private int64 spring_start_time;

    construct {
        // Off-screen strip rows must not draw or receive input over the header.
        overflow = Gtk.Overflow.HIDDEN;
    }

    public void set_content(CalendarDayGrid grid) {
        settle_animation();
        detach_primary();

        primary = grid;
        primary.set_parent(this);
        primary_rows = grid.row_count;
        primary_start = 0;
        primary_end = 0;
        primary_offset = 0;
        target_pending = false;
        queue_resize();
    }

    public void update_context(DateTime month, DateTime selected_date) {
        settle_animation();
        if (primary != null) {
            primary.set_context(month, selected_date);
        }
    }

    public void begin_drag(CalendarDayGrid? grid, DateTime month, DateTime selected_date, CalendarDayGrid settled_view, int week_start) {
        double preserved_velocity = spring_velocity;

        if (!drag_active) {
            settle_animation();
            detach_primary();

            assert_nonnull(grid);
            primary = grid;
            primary.set_parent(this);
            primary_rows = grid.row_count;
            primary_offset = VISIBLE_ROWS;
            drag_active = true;
            preserved_velocity = 0;
        } else if (animation_tick_id != 0) {
            remove_tick_callback(animation_tick_id);
            animation_tick_id = 0;
        }

        spring_active = false;
        target_pending = false;
        primary_start = primary_offset;
        primary_end = primary_offset;
        drag_week_start = week_start;
        drag_month = month;
        drag_selected_date = selected_date;
        this.settled_view = settled_view;
        drag_velocity = preserved_velocity;
        last_drag_time = 0;
        primary.set_context(month, selected_date);
        queue_allocate();
    }

    public DateTime drag_by_pixels(double pixels) {
        if (!drag_active || primary == null || get_height() == 0) {
            return drag_month;
        }

        double row_height = (double)get_height() / VISIBLE_ROWS;
        double delta_rows = pixels * DRAG_SCROLL_SPEED / row_height;
        int64 now = get_monotonic_time();
        if (last_drag_time != 0) {
            double elapsed = (now - last_drag_time) / 1000000.0;
            if (elapsed > 0 && elapsed < 0.1) {
                double instantaneous_velocity = delta_rows / elapsed;
                drag_velocity = drag_velocity * 0.7 + instantaneous_velocity * 0.3;
            } else if (elapsed >= 0.1) {
                drag_velocity = 0;
            }
        }
        last_drag_time = now;

        primary_offset += (float)delta_rows;
        normalize_drag_strip();
        queue_allocate();
        return nearest_drag_month(primary_offset, true);
    }

    public void update_drag_context(DateTime month, DateTime selected_date, CalendarDayGrid settled_view) {
        drag_month = month;
        drag_selected_date = selected_date;
        this.settled_view = settled_view;
        if (primary != null) {
            primary.set_context(month, selected_date);
        }
    }

    public DateTime end_drag() {
        if (!drag_active || primary == null) {
            return drag_month;
        }

        if (last_drag_time != 0 && get_monotonic_time() - last_drag_time >= 100000) {
            drag_velocity = 0;
        }

        // Include a short fling projection when choosing the destination, but
        // let the critically damped spring handle the actual remaining motion.
        double projected_offset = primary_offset + drag_velocity * 0.12;
        var target_month = nearest_drag_month(projected_offset);

        spring_start_offset = primary_offset;
        spring_target_offset = drag_month_row(target_month);
        spring_initial_velocity = drag_velocity;
        spring_velocity = drag_velocity;
        spring_start_time = 0;
        primary_start = primary_offset;
        primary_end = (float)spring_target_offset;

        var settings = Gtk.Settings.get_default();
        if (settings != null && !settings.gtk_enable_animations) {
            primary_offset = primary_end;
            drag_snap_to_target = true;
            queue_allocate();
            return target_month;
        }

        drag_snap_to_target = false;
        spring_active = true;
        animation_tick_id = add_tick_callback(animation_tick);
        queue_allocate();
        return target_month;
    }

    public void complete_drag() {
        if (drag_snap_to_target) {
            drag_snap_to_target = false;
            settle_animation();
        }
    }

    private void normalize_drag_strip() {
        // Keep three buffer rows on either side of the six-row viewport. The
        // buttons are recycled in six-week increments, so dragging is unbounded.
        while (primary_offset < 3) {
            primary.update_start_date(primary.start_date.add_days(-42));
            primary_offset += 6;
        }
        while (primary_offset > DRAG_ROWS - VISIBLE_ROWS - 3) {
            primary.update_start_date(primary.start_date.add_days(42));
            primary_offset -= 6;
        }
        primary.set_context(drag_month, drag_selected_date);
    }

    private DateTime nearest_drag_month(double offset, bool hysteresis = false) {
        DateTime nearest = drag_month;
        double nearest_distance = double.MAX;
        for (int difference = -6; difference <= 6; difference++) {
            var candidate = drag_month.add_months(difference);
            double distance = (drag_month_row(candidate) - offset).abs();
            if (distance < nearest_distance) {
                nearest = candidate;
                nearest_distance = distance;
            }
        }

        if (hysteresis) {
            double current_distance = (drag_month_row(drag_month) - offset).abs();
            // Small touchpad direction fluctuations should not repeatedly
            // crossfade the month styling around the exact midpoint.
            if (current_distance <= nearest_distance + MONTH_CHANGE_HYSTERESIS) {
                return drag_month;
            }
        }
        return nearest;
    }

    private int drag_month_row(DateTime month) {
        return weeks_between(primary.start_date, drag_grid_start(month));
    }

    private DateTime drag_grid_start(DateTime month) {
        int first_weekday = month.get_day_of_week() % 7;
        int leading_days = (first_weekday - drag_week_start + 7) % 7;
        return month.add_days(-leading_days);
    }

    private static int weeks_between(DateTime start, DateTime end) {
        var start_date = GLib.Date();
        start_date.set_dmy((GLib.DateDay)start.get_day_of_month(), start.get_month(), (GLib.DateYear)start.get_year());
        var end_date = GLib.Date();
        end_date.set_dmy((GLib.DateDay)end.get_day_of_month(), end.get_month(), (GLib.DateYear)end.get_year());
        return (int)((int64)end_date.get_julian() - (int64)start_date.get_julian()) / 7;
    }

    public void animate_strip(CalendarDayGrid grid, CalendarDayGrid settled_view, int start_offset, int end_offset, DateTime target_month, DateTime target_date) {
        settle_animation();
        detach_primary();

        this.settled_view = settled_view;
        primary = grid;
        primary.set_parent(this);
        primary_rows = grid.row_count;
        primary_start = start_offset;
        primary_end = end_offset;
        primary_offset = start_offset;

        this.target_month = target_month;
        this.target_date = target_date;
        target_pending = true;
        begin_animation();
    }

    public void animate_replace(CalendarDayGrid grid, int direction) {
        settle_animation();

        secondary = primary;
        secondary_rows = primary_rows;
        secondary_start = primary_offset;
        secondary_end = secondary_start + direction * VISIBLE_ROWS;

        primary = grid;
        primary.set_parent(this);
        primary_rows = grid.row_count;
        primary_start = -direction * VISIBLE_ROWS;
        primary_end = 0;
        primary_offset = primary_start;
        target_pending = false;
        begin_animation();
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
        if (spring_active) {
            return spring_tick(frame_clock);
        }

        if (animation_start == 0) {
            // Render one frame with the old context before changing CSS classes.
            animation_start = frame_clock.get_frame_time();
            return Source.CONTINUE;
        }

        apply_target_context();

        int64 elapsed = frame_clock.get_frame_time() - animation_start;
        float progress = (elapsed / 1000000.0f / ANIMATION_DURATION).clamp(0, 1);
        float eased_progress = Easing.ease_out_cubic(progress);
        primary_offset = primary_start + (primary_end - primary_start) * eased_progress;

        if (progress >= 1) {
            animation_tick_id = 0;
            finish_animation();
            return Source.REMOVE;
        }

        queue_allocate();
        return Source.CONTINUE;
    }

    private bool spring_tick(Gdk.FrameClock frame_clock) {
        if (spring_start_time == 0) {
            spring_start_time = frame_clock.get_frame_time();
            return Source.CONTINUE;
        }

        double elapsed = (frame_clock.get_frame_time() - spring_start_time) / 1000000.0;
        double displacement = spring_start_offset - spring_target_offset;
        double coefficient = spring_initial_velocity + SPRING_OMEGA * displacement;
        double decay = Math.exp(-SPRING_OMEGA * elapsed);
        double transient = (displacement + coefficient * elapsed) * decay;
        primary_offset = (float)(spring_target_offset + transient);
        spring_velocity = (coefficient - SPRING_OMEGA * (displacement + coefficient * elapsed)) * decay;

        bool settled = (primary_offset - spring_target_offset).abs() < 0.001 && spring_velocity.abs() < 0.01;
        if ((settled && elapsed > 0.05) || elapsed >= 1.5) {
            primary_offset = (float)spring_target_offset;
            spring_active = false;
            animation_tick_id = 0;
            finish_animation();
            return Source.REMOVE;
        }

        queue_allocate();
        return Source.CONTINUE;
    }

    private void settle_animation() {
        if (animation_tick_id != 0) {
            remove_tick_callback(animation_tick_id);
            animation_tick_id = 0;
        }
        finish_animation();
    }

    private void finish_animation() {
        apply_target_context();
        primary_offset = primary_end;
        spring_active = false;
        drag_active = false;

        if (settled_view != null) {
            // Do not leave the resting calendar on a fractional strip transform.
            // Besides being unnecessary after the animation, it can leave faint
            // row artifacts at the viewport edge on subsequent redraws.
            primary.unparent();
            primary = settled_view;
            settled_view = null;
            primary.set_parent(this);
            primary_rows = primary.row_count;
            primary_start = 0;
            primary_end = 0;
            primary_offset = 0;
        }

        if (secondary != null) {
            secondary.unparent();
            secondary = null;
        }

        animation_start = 0;
        queue_allocate();
    }

    private void apply_target_context() {
        if (target_pending && primary != null) {
            primary.set_context(target_month, target_date);
            target_pending = false;
        }
    }

    public override void measure(Gtk.Orientation orientation, int for_size, out int minimum, out int natural, out int minimum_baseline, out int natural_baseline) {
        minimum = 0;
        natural = 0;
        minimum_baseline = -1;
        natural_baseline = -1;

        if (primary == null) {
            return;
        }

        primary.measure(orientation, for_size, out minimum, out natural, null, null);
        if (orientation == Gtk.Orientation.VERTICAL) {
            minimum = minimum * VISIBLE_ROWS / primary_rows;
            natural = natural * VISIBLE_ROWS / primary_rows;
        }

        if (secondary != null) {
            int secondary_minimum;
            int secondary_natural;
            secondary.measure(orientation, for_size, out secondary_minimum, out secondary_natural, null, null);
            if (orientation == Gtk.Orientation.VERTICAL) {
                secondary_minimum = secondary_minimum * VISIBLE_ROWS / secondary_rows;
                secondary_natural = secondary_natural * VISIBLE_ROWS / secondary_rows;
            }
            minimum = int.max(minimum, secondary_minimum);
            natural = int.max(natural, secondary_natural);
        }
    }

    public override void size_allocate(int width, int height, int baseline) {
        if (secondary != null) {
            float progress = (primary_offset - primary_start) / (primary_end - primary_start);
            float secondary_offset = secondary_start + (secondary_end - secondary_start) * progress;
            allocate_child(secondary, secondary_rows, secondary_offset, width, height);
        }

        if (primary != null) {
            allocate_child(primary, primary_rows, primary_offset, width, height);
            // Recycling suppression only applies to the style update caused by
            // changing the strip's dates, not to ordinary drag-month changes.
            primary.remove_css_class("recycling");
        }
    }

    private void allocate_child(CalendarDayGrid child, int rows, float offset, int width, int height) {
        float row_height = (float)height / VISIBLE_ROWS;
        int child_height = (int)Math.ceil(row_height * rows);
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

    public override void dispose() {
        if (animation_tick_id != 0) {
            remove_tick_callback(animation_tick_id);
            animation_tick_id = 0;
        }
        if (primary != null) {
            primary.unparent();
            primary = null;
        }
        if (secondary != null) {
            secondary.unparent();
            secondary = null;
        }
        settled_view = null;
        base.dispose();
    }
}

class CompactCalendar : Gtk.Box {
    private const int DAYS_IN_WEEK = 7;
    private const int WEEKS_SHOWN = 6;
    private const double SCROLL_WHEEL_PIXELS = 15;

    public DateTime selected_date { get; private set; }

    private bool has_selected_date;
    private DateTime displayed_month;
    private int week_start;
    private Gtk.Stack month_stack;
    private Gtk.Label year_label;
    private CalendarGridAnimator grid_animator;
    private bool smooth_scroll_active;
    private DateTime smooth_scroll_anchor_date;
    private DateTime smooth_scroll_anchor_month;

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

        week_start = get_locale_week_start();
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

        grid_animator = new CalendarGridAnimator();
        grid_animator.add_css_class("animation-bin");
        append(grid_animator);

        var scroll_controller = new Gtk.EventControllerScroll(Gtk.EventControllerScrollFlags.VERTICAL);
        scroll_controller.scroll.connect(handle_scroll);
        scroll_controller.scroll_begin.connect(handle_scroll_begin);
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

    private CalendarDayGrid create_grid(DateTime month, DateTime selected, DateTime start_date, int row_count) {
        var grid = new CalendarDayGrid(month, selected, start_date, row_count);
        grid.day_activated.connect(handle_day_activated);
        return grid;
    }

    private int get_leading_days(DateTime month) {
        int first_weekday = month.get_day_of_week() % DAYS_IN_WEEK;
        return (first_weekday - week_start + DAYS_IN_WEEK) % DAYS_IN_WEEK;
    }

    private DateTime get_grid_start(DateTime month) {
        return month.add_days(-get_leading_days(month));
    }

    public void set_date(DateTime date, bool animate = true) {
        if (has_selected_date && animate && same_day(selected_date, date)) {
            return;
        }

        smooth_scroll_active = false;
        if (!has_selected_date) {
            selected_date = date;
            displayed_month = new DateTime.local(date.get_year(), date.get_month(), 1, 0, 0, 0);
            has_selected_date = true;

            update_header();
            grid_animator.set_content(create_grid(displayed_month, selected_date, get_grid_start(displayed_month), WEEKS_SHOWN));
            return;
        }

        if (!animate) {
            selected_date = date;
            displayed_month = new DateTime.local(date.get_year(), date.get_month(), 1, 0, 0, 0);
            update_header();
            grid_animator.set_content(create_grid(displayed_month, selected_date, get_grid_start(displayed_month), WEEKS_SHOWN));
            return;
        }

        var previous_date = selected_date;
        var previous_month = displayed_month;
        selected_date = date;
        displayed_month = new DateTime.local(date.get_year(), date.get_month(), 1, 0, 0, 0);
        update_header();

        int old_month_index = previous_month.get_year() * 12 + previous_month.get_month() - 1;
        int new_month_index = displayed_month.get_year() * 12 + displayed_month.get_month() - 1;
        int month_difference = new_month_index - old_month_index;

        if (month_difference == 0) {
            grid_animator.update_context(displayed_month, selected_date);
            return;
        }

        if (month_difference == 1 || month_difference == -1) {
            var earlier_month = month_difference == 1 ? previous_month : displayed_month;
            int days_in_earlier_month = earlier_month.add_months(1).add_days(-1).get_day_of_month();
            // The next month starts in the row immediately after its predecessor's
            // first day, which is always four or five rows into the strip.
            int row_shift = (get_leading_days(earlier_month) + days_in_earlier_month) / DAYS_IN_WEEK;
            int start_offset = month_difference == 1 ? 0 : row_shift;
            int end_offset = month_difference == 1 ? row_shift : 0;

            var strip = create_grid(
                previous_month,
                previous_date,
                get_grid_start(earlier_month),
                row_shift + WEEKS_SHOWN
                );
            var settled_view = create_grid(displayed_month, selected_date, get_grid_start(displayed_month), WEEKS_SHOWN);
            grid_animator.animate_strip(strip, settled_view, start_offset, end_offset, displayed_month, selected_date);
        } else {
            var grid = create_grid(displayed_month, selected_date, get_grid_start(displayed_month), WEEKS_SHOWN);
            grid_animator.animate_replace(grid, month_difference > 0 ? 1 : -1);
        }
    }

    private void update_header() {
        month_stack.visible_child_name = displayed_month.get_month().to_string();
        year_label.label = displayed_month.format("%Y");
    }

    private static bool same_day(DateTime first, DateTime second) {
        return first.get_year() == second.get_year()
               && first.get_day_of_year() == second.get_day_of_year();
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

    private bool handle_scroll(Gtk.EventControllerScroll? controller, double dx, double dy) {
        bool smooth = controller != null && controller.get_unit() == Gdk.ScrollUnit.SURFACE;
        if (controller != null) {
            var event = controller.get_current_event();
            if (event is Gdk.ScrollEvent) {
                var scroll_event = (Gdk.ScrollEvent)event;
                if (scroll_event.is_stop()) {
                    return true;
                }
                smooth = scroll_event.get_direction() == Gdk.ScrollDirection.SMOOTH;
            }
        }

        if (!smooth) {
            reset_smooth_scroll();
            if (dy < 0) {
                handle_previous_month();
            } else if (dy > 0) {
                handle_next_month();
            }
            return true;
        }

        begin_smooth_scroll();
        double pixels = controller.get_unit() == Gdk.ScrollUnit.WHEEL ? dy * SCROLL_WHEEL_PIXELS : dy;
        var month = grid_animator.drag_by_pixels(pixels);
        update_smooth_scroll_month(month);
        return true;
    }

    private void handle_scroll_begin() {
        begin_smooth_scroll();
    }

    private void handle_scroll_end() {
        if (!smooth_scroll_active) {
            return;
        }

        var target_month = grid_animator.end_drag();
        update_smooth_scroll_month(target_month);
        grid_animator.complete_drag();
        smooth_scroll_active = false;
    }

    private void begin_smooth_scroll() {
        if (smooth_scroll_active) {
            return;
        }

        smooth_scroll_active = true;
        smooth_scroll_anchor_date = selected_date;
        smooth_scroll_anchor_month = displayed_month;

        CalendarDayGrid? strip = null;
        if (!grid_animator.drag_strip_active) {
            strip = create_grid(displayed_month, selected_date, get_grid_start(displayed_month).add_days(-42), CalendarGridAnimator.DRAG_ROWS);
        }
        var settled_view = create_grid(displayed_month, selected_date, get_grid_start(displayed_month), WEEKS_SHOWN);
        grid_animator.begin_drag(strip, displayed_month, selected_date, settled_view, week_start);
    }

    private void update_smooth_scroll_month(DateTime month) {
        if (month.get_year() == displayed_month.get_year() && month.get_month() == displayed_month.get_month()) {
            return;
        }

        int anchor_month_index = smooth_scroll_anchor_month.get_year() * 12 + smooth_scroll_anchor_month.get_month() - 1;
        int new_month_index = month.get_year() * 12 + month.get_month() - 1;
        selected_date = smooth_scroll_anchor_date.add_months(new_month_index - anchor_month_index);
        displayed_month = new DateTime.local(month.get_year(), month.get_month(), 1, 0, 0, 0);
        update_header();

        var settled_view = create_grid(displayed_month, selected_date, get_grid_start(displayed_month), WEEKS_SHOWN);
        grid_animator.update_drag_context(displayed_month, selected_date, settled_view);
    }

    private void reset_smooth_scroll() {
        if (!smooth_scroll_active) {
            return;
        }

        smooth_scroll_active = false;
        grid_animator.set_content(create_grid(displayed_month, selected_date, get_grid_start(displayed_month), WEEKS_SHOWN));
    }

    private void handle_day_activated(DateTime date) {
        set_date(date);
    }
}
