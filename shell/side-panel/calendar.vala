[CCode(cname = "nl_langinfo", cheader_filename = "langinfo.h")]
private extern unowned char* nl_langinfo(int item);

[CCode(cname = "_NL_TIME_FIRST_WEEKDAY", cheader_filename = "langinfo.h")]
private extern const int NL_TIME_FIRST_WEEKDAY;

[CCode(cname = "_NL_TIME_WEEK_1STDAY", cheader_filename = "langinfo.h")]
private extern const int NL_TIME_WEEK_1STDAY;

class CompactCalendar : Gtk.Box {
    private const int DAYS_IN_WEEK = 7;
    private const int WEEKS_SHOWN = 6;
    private const int DAY_COUNT = DAYS_IN_WEEK * WEEKS_SHOWN;

    public DateTime selected_date { get; private set; }

    private DateTime displayed_month;
    private int week_start;
    private Gtk.Stack month_stack;
    private Gtk.Label year_label;
    private Gtk.Button[] day_buttons = new Gtk.Button[DAY_COUNT];
    private DateTime?[] day_dates = new DateTime?[DAY_COUNT];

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

        var grid = new Gtk.Grid();
        grid.column_homogeneous = true;
        grid.row_homogeneous = true;
        grid.add_css_class("day-grid");

        // this is 0 for Sunday through 6 for Saturday.
        week_start = get_locale_week_start();
        var sunday = new DateTime.local(2024, 1, 7, 0, 0, 0);
        for (int column = 0; column < DAYS_IN_WEEK; column++) {
            var weekday = sunday.add_days((week_start + column) % DAYS_IN_WEEK);
            var label = new Gtk.Label(weekday.format("%a"));
            label.add_css_class("weekday");
            label.xalign = 0.5f;
            grid.attach(label, column, 0);
        }

        for (int i = 0; i < DAY_COUNT; i++) {
            var button = new Gtk.Button.with_label("");
            button.add_css_class("day");
            button.can_focus = false;
            button.focus_on_click = false;
            button.hexpand = true;
            button.clicked.connect(handle_day_clicked);
            day_buttons[i] = button;
            grid.attach(button, i % DAYS_IN_WEEK, i / DAYS_IN_WEEK + 1);
        }
        append(grid);

        var scroll_controller = new Gtk.EventControllerScroll(Gtk.EventControllerScrollFlags.VERTICAL | Gtk.EventControllerScrollFlags.DISCRETE);
        scroll_controller.scroll.connect(handle_scroll);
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

    public void set_date(DateTime date) {
        selected_date = date;
        displayed_month = new DateTime.local(date.get_year(), date.get_month(), 1, 0, 0, 0);
        update_calendar();
    }

    private void update_calendar() {
        month_stack.visible_child_name = displayed_month.get_month().to_string();
        year_label.label = displayed_month.format("%Y");

        // Convert GLib's Monday-based weekday numbering to Sunday-based.
        int first_weekday = displayed_month.get_day_of_week() % DAYS_IN_WEEK;
        int days_before_month = (first_weekday - week_start + DAYS_IN_WEEK) % DAYS_IN_WEEK;
        var date = displayed_month.add_days(-days_before_month);
        var today = new DateTime.now_local();

        for (int i = 0; i < DAY_COUNT; i++) {
            day_dates[i] = date;
            var button = day_buttons[i];
            button.label = date.get_day_of_month().to_string();

            if (same_day(date, selected_date)) {
                button.add_css_class("selected");
            } else {
                button.remove_css_class("selected");
            }

            if (same_day(date, today)) {
                button.add_css_class("today");
            } else {
                button.remove_css_class("today");
            }

            if (date.get_month() == displayed_month.get_month()) {
                button.remove_css_class("other-month");
            } else {
                button.add_css_class("other-month");
            }

            date = date.add_days(1);
        }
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
        if (dy < 0) {
            handle_previous_month();
        } else if (dy > 0) {
            handle_next_month();
        }

        return true;
    }

    private void handle_day_clicked(Gtk.Button button) {
        for (int i = 0; i < DAY_COUNT; i++) {
            if (day_buttons[i] == button) {
                set_date(day_dates[i]);
                break;
            }
        }
    }
}
