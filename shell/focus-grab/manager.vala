namespace HyprlandFocusGrab {
public bool is_supported() {
    var globals = AstalWl.Registry.get_default().find_globals("hyprland_focus_grab_manager_v1");
    return globals != null && !globals.is_empty();
}

internal class GrabManager : Object {
    private static GrabManager? instance;

    public static GrabManager get_default() {
        if (instance == null) {
            instance = new GrabManager();
        }
        return instance;
    }

    private HyprlandFocusGrabManagerV1? manager;

    public bool is_available {
        get { return manager != null; }
    }

    public HyprlandFocusGrabV1? create_grab() {
        if (manager != null) {
            return manager.create_grab();
        }
        return null;
    }

    private GrabManager() {
        var registry = AstalWl.get_default();
        unowned var wl_registry = registry.get_registry();
        if (wl_registry == null) {
            warning("Wayland registry unavailable; hyprland_focus_grab_manager_v1 disabled");
            return;
        }

        var globals = registry.find_globals("hyprland_focus_grab_manager_v1");
        var manager_global = globals != null ? globals.nth_data(0) : null;
        if (manager_global == null) {
            warning("Compositor does not support hyprland_focus_grab_manager_v1; focus grabbing disabled");
            return;
        }

        manager = wl_registry.bind<HyprlandFocusGrabManagerV1>(
            manager_global.name,
            ref HyprlandFocusGrabManagerV1.iface,
            uint.min(manager_global.version, 1)
            );
    }
}
}
