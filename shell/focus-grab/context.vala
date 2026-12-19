namespace HyprlandFocusGrab {
internal struct WindowSignalHandlers {
    ulong realize;
    ulong destroy;
}

/**
 * An object that automatically manages grabs on windows.
 * To use, add some windows and set the active property to true to begin the grab;
 * the cleared signal will be emitted once the grab is clicked away,
 * or you can set active to false to terminate it yourself.
 */
public class GrabContext : Object {
    private Grab? grab;
    private HashTable<unowned Gtk.Window, WindowSignalHandlers?> windows;

    /**
     * Whether the grab is active (a click outside any surface added to this object will be consumed).
     * Upon clicking away the grab is automatically deactivated.
     */
    public bool active {
        get {
            return grab != null;
        }

        set {
            // create or destroy the grab
            if (value) {
                if (grab != null) {
                    return;
                }
                grab = Grab.create();
                if (grab == null) {
                    return;
                }
                windows.foreach((window, handlers) => {
                        unowned var surf = get_wl_surface_for_window(window);
                        if (surf != null) {
                            grab.add(surf);
                        }
                    });
                grab.cleared.connect(handle_cleared);
                grab.commit();
            } else {
                if (grab == null) {
                    return;
                }
                grab = null;
            }
        }
    }

    construct {
        windows = new HashTable<unowned Gtk.Window, WindowSignalHandlers?>(direct_hash, direct_equal);
    }

    public override void dispose() {
        grab = null;
        windows.remove_all();
        base.dispose();
    }

    /** Add a window to the grab, which means its surfaces will be normally interactable while the grab is active. */
    public void add(Gtk.Window window) {
        if (windows.contains(window)) {
            return;
        }

        WindowSignalHandlers? handlers = WindowSignalHandlers() {
            realize = Signal.connect_object(window, "realize", (Callback)call_handle_realized, this, 0),
            destroy = Signal.connect_object(window, "destroy", (Callback)call_destroy, this, 0),
        };
        windows.set(window, handlers);

        unowned var surf = get_wl_surface_for_window(window);
        if ((grab != null) && (surf != null)) {
            grab.add(surf);
            grab.commit();
        }
    }

    /**
     * Remove a window from the grab. Note that normally you do not need to call this function;
     * it is called automatically when the window is destroyed.
     */
    public void remove(Gtk.Window window) {
        unowned WindowSignalHandlers? handlers = windows.lookup(window);
        if (handlers == null) {
            return;
        }
        window.disconnect(handlers.realize);
        window.disconnect(handlers.destroy);
        windows.remove(window);

        unowned var surf = get_wl_surface_for_window(window);
        if ((grab != null) && (surf != null)) {
            grab.remove(surf);
            grab.commit();
        }
    }

    /** Emitted when the grab is clicked away (active is also set to false). */
    public signal void cleared();

    private static void call_handle_realized(Gtk.Window window, GrabContext self) {
        self.handle_realized(window);
    }

    private static void call_destroy(Gtk.Window window, GrabContext self) {
        self.remove(window);
    }

    private void handle_realized(Gtk.Window window) {
        if (grab != null) {
            unowned var surf = get_wl_surface_for_window(window);
            if (surf != null) {
                grab.add(surf);
                grab.commit();
            }
        }
    }

    private void handle_cleared() {
        active = false;
        cleared();
    }

    private static unowned Wl.Surface? get_wl_surface_for_window(Gtk.Window window) {
        var surf = window.get_surface() as Gdk.Wayland.Surface;
        if (surf == null) {
            return null;
        }
        return surf.get_wl_surface();
    }
}
}
