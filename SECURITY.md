# Security

Midas Well holds two powerful permissions: Accessibility (it can click and type
in any app) and Input Monitoring. This is how it uses them.

- It makes no network connections and collects nothing.
- It opens only the touch controller, not keyboards or other mice.
- The config file can press keys and run commands. It is refused if it, or the
  folder it is in, belongs to or can be changed by another user of the Mac.
  Anything running as you can still edit it.
- Commands from the config run without midas's permissions. A command that
  needs Accessibility has to be granted it separately.
- The log (`~/Library/Logs/midas.log`) holds device names, display
  and window positions, and errors. It holds no touches unless you add `--verbose`.
- Recordings made with `run --record` hold every touch position, readable only
  by you. Taps on an on-screen keyboard give away what was typed, so do not
  record while entering a password, and look at a recording before sharing it.
- Any USB device that says it is a touch screen can click while midas runs.
  Use `--device <vid:pid>` to accept only yours.

It uses a few private macOS calls: magnify and rotate events, hiding the
pointer from the background, and starting commands without its permissions.

## Reporting a problem

Please use "Report a vulnerability" on the repository's Security tab, not a
public issue.
