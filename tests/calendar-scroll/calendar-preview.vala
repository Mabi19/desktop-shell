class CalendarScrollPreview : Gtk.Application {
    private CompactCalendar calendar;
    private Gtk.Label selected_label;

    public CalendarScrollPreview() {
        Object(application_id: "land.mabi.CalendarScrollPreview", flags: ApplicationFlags.DEFAULT_FLAGS);
    }

    protected override void activate() {
        var window = new Gtk.ApplicationWindow(this);
        window.title = "Calendar scroll test";

        var content = new Gtk.Box(Gtk.Orientation.VERTICAL, 12);
        content.halign = Gtk.Align.FILL;
        content.valign = Gtk.Align.FILL;

        var instructions = new Gtk.Label("Smooth scroll: one month per gesture · Escape: quit · Keep the pointer still during the test");
        content.append(instructions);

        calendar = new CompactCalendar();
        calendar.halign = Gtk.Align.FILL;
        calendar.vexpand = true;
        content.append(calendar);

        selected_label = new Gtk.Label(null);
        content.append(selected_label);
        window.child = content;

        string? styles = Environment.get_variable("CALENDAR_STYLES");
        if (styles != null) {
            var provider = new Gtk.CssProvider();
            provider.load_from_path(styles);
            Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
        }

        var scroll_observer = new Gtk.EventControllerScroll(Gtk.EventControllerScrollFlags.VERTICAL);
        scroll_observer.propagation_phase = Gtk.PropagationPhase.CAPTURE;
        scroll_observer.scroll.connect(log_scroll);
        calendar.add_controller(scroll_observer);

        var motion_observer = new Gtk.EventControllerMotion();
        motion_observer.enter.connect(handle_pointer_enter);
        motion_observer.leave.connect(handle_pointer_leave);
        calendar.add_controller(motion_observer);

        var key_controller = new Gtk.EventControllerKey();
        key_controller.key_pressed.connect(handle_key_pressed);
        ((Gtk.Widget)window).add_controller(key_controller);

        calendar.notify["selected-date"].connect(update_selected_date);
        update_selected_date();

        window.fullscreen();
        window.present();
        print("CALENDAR_PREVIEW_READY\n");
        stdout.flush();

        string? timeout = Environment.get_variable("CALENDAR_PREVIEW_TIMEOUT");
        if (timeout != null) {
            uint timeout_ms = uint.parse(timeout);
            if (timeout_ms > 0) {
                Timeout.add(timeout_ms, quit_timeout);
            }
        }
    }

    private bool log_scroll(Gtk.EventControllerScroll controller, double dx, double dy) {
        int direction = -1;
        bool stop = false;
        var event = controller.get_current_event();
        if (event is Gdk.ScrollEvent) {
            var scroll_event = (Gdk.ScrollEvent)event;
            direction = scroll_event.get_direction();
            stop = scroll_event.is_stop();
        }
        print("scroll: unit=%d direction=%d stop=%s dx=%.2f dy=%.2f\n", controller.get_unit(), direction, stop.to_string(), dx, dy);
        stdout.flush();
        return false;
    }

    private void handle_pointer_enter(Gtk.EventControllerMotion controller, double x, double y) {
        print("CALENDAR_POINTER_ENTER\n");
        stdout.flush();
    }

    private void handle_pointer_leave(Gtk.EventControllerMotion controller) {
        print("CALENDAR_POINTER_LEAVE\n");
        stdout.flush();
    }

    private bool handle_key_pressed(Gtk.EventControllerKey controller, uint keyval, uint keycode, Gdk.ModifierType state) {
        if (keyval == Gdk.Key.Escape) {
            quit();
            return true;
        }
        return false;
    }

    private void update_selected_date() {
        selected_label.label = calendar.selected_date.format("Selected: %Y-%m-%d");
        print("%s\n", selected_label.label);
        stdout.flush();
    }

    private bool quit_timeout() {
        quit();
        return Source.REMOVE;
    }
}

int main(string[] args) {
    var app = new CalendarScrollPreview();
    return app.run(args);
}
