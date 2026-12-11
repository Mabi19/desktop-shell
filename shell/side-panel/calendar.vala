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

    public DateTime start_date { get; construct; }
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
            button.add_css_class("day");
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
    private const float ANIMATION_DURATION = 0.2f;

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
    private const double SMOOTH_SCROLL_THRESHOLD = 40;
    private const double SMOOTH_WHEEL_THRESHOLD = 3;

    public DateTime selected_date { get; private set; }

    private bool has_selected_date;
    private DateTime displayed_month;
    private int week_start;
    private Gtk.Stack month_stack;
    private Gtk.Label year_label;
    private CalendarGridAnimator grid_animator;
    private double smooth_scroll_delta;
    private bool smooth_scroll_finished;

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

        if (same_day(selected_date, date)) {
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

        // A smooth gesture changes exactly one month once it crosses the
        // threshold. Remaining deltas and kinetic scrolling are ignored until
        // scroll-end, so one physical gesture cannot restart the animation.
        if (smooth_scroll_finished) {
            return true;
        }

        smooth_scroll_delta += dy;
        // GDK can report smooth input in either surface pixels or fractional
        // wheel units, depending on the backend and input device.
        double threshold = controller.get_unit() == Gdk.ScrollUnit.WHEEL ? SMOOTH_WHEEL_THRESHOLD : SMOOTH_SCROLL_THRESHOLD;
        if (smooth_scroll_delta.abs() >= threshold) {
            if (smooth_scroll_delta < 0) {
                handle_previous_month();
            } else {
                handle_next_month();
            }
            smooth_scroll_finished = true;
        }

        return true;
    }

    private void handle_scroll_begin() {
        reset_smooth_scroll();
    }

    private void handle_scroll_end() {
        reset_smooth_scroll();
    }

    private void reset_smooth_scroll() {
        smooth_scroll_delta = 0;
        smooth_scroll_finished = false;
    }

    private void handle_day_activated(DateTime date) {
        set_date(date);
    }
}
