/*
 * Oculus Desktop: opens the firewall for media sharing only while it is switched on.
 * Runs the polkit-gated helper installed in libexecdir (see data/oculus-sharing-firewall.in).
 */
public class Sharing.Backend.Firewall : Object {
    public async bool set_open (bool open) {
        try {
            var process = new Subprocess (
                SubprocessFlags.STDERR_PIPE,
                "pkexec", Config.FIREWALL_HELPER, open ? "enable" : "disable"
            );
            yield process.wait_check_async ();
            return true;
        } catch (Error e) {
            // Cancelled authentication also ends up here
            warning ("Changing the firewall for media sharing failed: %s", e.message);
            return false;
        }
    }
}
