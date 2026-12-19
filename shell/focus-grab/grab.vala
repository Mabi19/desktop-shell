namespace HyprlandFocusGrab {
internal class Grab : Object {
    private HyprlandFocusGrabV1 wl_grab;
    private const HyprlandFocusGrabV1Listener grab_listener = {
        handle_cleared,
    };

    private Grab(owned HyprlandFocusGrabV1 wl_grab) {
        this.wl_grab = (owned)wl_grab;
        this.wl_grab.add_listener(grab_listener, this);
    }

    public static Grab? create() {
        var wl_grab = GrabManager.get_default().create_grab();
        if (wl_grab == null) {
            return null;
        }
        return new Grab((owned)wl_grab);
    }

    /**
     * Add a surface to the grab. Doesn't take effect until commit() is called.
     */
    public void add(Wl.Surface surface) {
        wl_grab.add_surface(surface);
    }

    /**
     * Remove a surface from the grab. Doesn't take effect until commit() is called.
     * Note that surfaces are removed automatically once they are unrealized.
     */
    public void remove(Wl.Surface surface) {
        wl_grab.remove_surface(surface);
    }

    /**
     * Apply the pending state. The grab will only be active if at least one surface was added to it.
     */
    public void commit() {
        wl_grab.commit();
    }

    private void handle_cleared() {
        cleared();
    }

    public signal void cleared();
}
}
