# Midas Well

**The golden touch for external touch screens on Mac.**

Apple finally makes a Mac with a touch screen: the newest, priciest MacBook Pro,
and only for its built-in display. Older Macs don't get it, and plugging in a
touch monitor gets you a confused mouse. So we figured we midas well build our
own driver.

Midas Well is a user-space driver that makes an external USB touch screen work as a pointer
on macOS. It reads the panel's HID reports with IOHIDManager, maps each contact
to the bounds of the panel's display and posts CGEvents. No kernel extension,
no DriverKit, SIP stays on.

Written for the MSI MP161E6T and tested only on it, on macOS 27. Other panels
that follow the Windows precision-touch layout may work; see
[docs/hardware.md](docs/hardware.md), also if macOS does not see your panel.
On the MSI, touch must first be switched on in the monitor's on-screen menu.

It can click and type in any app, so read [SECURITY.md](SECURITY.md) for what
it does with that.

## Build

```
swift build -c release
.build/release/midas --help
```

Needs the Xcode command line tools.

## Use

```
midas probe            # is a touch controller enumerated? exits 1 if not
midas probe --watch    # print HID devices as they come and go
midas displays         # display IDs, names and bounds
midas run --dry-run --verbose   # print frames and events, post nothing
midas run              # post real pointer events
midas dump [--mode 2]  # raw reports from every interface of the panel
```

`run` uses the first HID touch screen (usage page 0x0D, usage 0x04) and the only
external display. With more than one, say which is the touch screen, by part of
its name or its ID: `--display <name|id>`, or in the config

```json
{ "display": "MP161" }
```

A name is better than an ID, which can change when the monitor is replugged.
`--device <vid:pid>` picks the touch controller.

While the touch screen's display is unplugged, touches are ignored. When it
comes back, `run` finds it again, also under a new ID.

| Touch | Result |
|---|---|
| Tap | Left click at that point; a second tap nearby is a double click |
| One finger moving | Scroll, like two fingers. The panel often misses the second finger of a light two-finger scroll, so one finger scrolls too. Set `"oneFingerScroll": false` to make it drag instead |
| Touch and hold, then move | Left drag (select text, move windows), once the finger has been still for 0.25 s (`"holdDelay"`); a second finger within 0.6 s still turns it into a scroll |
| Touch and hold still | Right click after 0.7 s, as a long press on an iPad (`"longPressRightClick"`; 0 turns it off, and holding then presses the button, as press and hold). A held finger may drift up to 12 pt |
| Tap, then touch and move | Left drag straight away, as tap-and-drag on the trackpad: the second touch must land within 0.35 s of the tap, at the same spot |
| Swipe in from a screen edge | `edge-left`, `edge-right`, `edge-top`, `edge-bottom` |
| Two fingers moving | Scroll; the content follows the fingers and coasts on after a flick, like the trackpad. A touch stops it |
| Two fingers spreading or closing | Zoom in or out (pinch), as on the trackpad. It must start before the fingers scroll; once a scroll has started it stays a scroll |
| Two fingers twisting | Rotate (photos in Preview and Photos, Maps), with the trackpad's rotate gesture events. Like a pinch, it must start before a scroll, and a touch that starts as a pinch only zooms. `"rotate": false` turns it off; `"rotateDistance"` (default 24) is how far, in points, the fingers must move around each other |
| Two-finger tap | Right click |
| Three, four or five fingers | `three-swipe-left/right/up/down`, `three-tap`, and the same for four and five |

Gestures with more than one finger need the panel in multi-touch mode. `run`
switches the panel into it on startup (read feature 2, then write Device Mode 2)
and back to mouse mode on exit.

### Gesture actions

```
midas gestures          # list every gesture and its action
midas gestures --init   # write the defaults to ~/.config/midas/gestures.json
```

Each gesture maps to a key combination (`cmd+tab`, `option+space`,
`ctrl+right`), a shell command (`"shell: open -a Notes"`, run without midas's own privacy permissions), `"app-switcher"`,
`"call-window"`, `"keyboard"` or `"none"`.
`"edgeMargin"` sets how wide the edge zones are, as a fraction of the display
(default 0.025; 0 turns edge swipes off). `"scrollScale"` multiplies scroll
distances (default 1.0; negative reverses the direction). The defaults:

| Gesture | Action |
|---|---|
| `three-swipe-right` / `three-swipe-left` | `app-switcher` |
| `three-swipe-up` / `three-swipe-down` | `ctrl+up` / `ctrl+down` (Mission Control, App Exposé) |
| `three-tap` | `cmd+space` (Spotlight) |
| `four-tap` | `call-window` |
| `four-swipe-left` / `four-swipe-right` | `ctrl+right` / `ctrl+left` (switch Spaces) |
| `edge-left` | `app-switcher` |
| `edge-right` | `cmd+space` (Spotlight) |
| `edge-top` | `ctrl+up` |
| `edge-bottom` | `keyboard` |

Scrolling settings: `"momentumDeceleration"` is the share of speed kept per
millisecond while coasting (default 0.996; higher coasts longer, 0 turns
momentum off). `"minFlingSpeed"` is the slowest release, in points per
second, that coasts (default 300). `"scrollSmoothing"` from 0.1 to 1 weights
each new finger position (default 0.6; 1 is raw input, lower is steadier but
lags more). `"landingWindow"` is how long after the first touch, in seconds,
more fingers still count (default 0.06, at most 0.3): fingers of one hand
rarely land together, so drags and scrolls wait that long before starting. `"flingFitWindow"` is how much of the stroke
before the lift, in seconds, sets the fling speed (default 0.03): a straight
line fitted through the finger's raw positions, so a flick that is still
speeding up flings as fast as it was moving.

If a second finger lands within 0.6 s of the first touch, and the first
finger has dragged less than 40 points, the button is let go and the touch
becomes a scroll. If one finger of a scroll drops out or lifts first, the
other keeps scrolling without a jump, so a staggered lift still flings.

`app-switcher` holds Cmd and opens the app switcher: a swipe right starts
with Cmd-Tab, a swipe left with Cmd-Shift-Tab. Keep the fingers down and slide
sideways to move through the apps, one step per `"switcherStep"` points
(default 100); lift to switch. Ctrl-C never leaves Cmd held down.

A pinch is two fingers whose spacing changes by `"pinchDistance"` points
(default 18) and by more than their midpoint has moved. `"pinch"` says what it
does:

- `"magnify"` (the default) posts the trackpad's magnify gesture events, so
  Maps, Preview, Photos and browsers zoom smoothly. macOS has no public API for
  these: they use the private event fields that Hammerspoon uses.
- `"keys"` presses cmd+= or cmd+- for each 1.2× of zoom (`"pinchKeyStep"`). It
  works in most apps that zoom, in steps.
- `"none"` turns pinching off; two fingers only scroll.

`midas pinchtest` zooms in and back out at the mouse pointer with magnify
events, and `midas pinchtest --keys` does the same with the keys. Run it with
the pointer over a map or a web page to see which one works on your macOS.

The mouse pointer is hidden while a touch uses it (`"hideCursor"`, default
true). After the touch it goes back to where it was on the other screen and
shows again, once the fingers have been up for `"returnPointerDelay"` seconds
(default 0.6, long enough for a double tap). It waits for momentum scrolling
and the app switcher to finish, and stays put if the mouse or trackpad has
already moved it off the panel. `"returnPointer": false` leaves it on the
panel. Hiding the pointer from a background tool uses a private window server
setting (`SetsCursorInBackground`), as cursor-hiding utilities do.

`"touchFeedback"` (default true) shows what a touch did: a ripple where a click
or right click lands, and a short fading streak behind fingers that move
(scrolls, swipes, drags). A scroll shows no ripple. The window it draws on
lets every click through.

### Per-app gestures

An `"apps"` section changes gestures in particular apps, by bundle ID or app
name; every other gesture, and every other app, keeps the global action.
`"none"` turns a gesture off in that app:

```json
{
  "apps": {
    "com.brave.Browser": { "three-swipe-left": "cmd+[", "three-swipe-right": "cmd+]" },
    "Terminal": { "three-swipe-left": "cmd+shift+[", "three-swipe-right": "cmd+shift+]" },
    "Preview": { "three-tap": "none" }
  }
}
```

The app is the frontmost one when the gesture fires. `midas gestures` lists
the overrides; `osascript -e 'id of app "Brave Browser"'` prints an app's
bundle ID.

### On-screen keyboard

`keyboard` (on `edge-bottom` by default: swipe up from the bottom edge of the
touch screen) shows or hides macOS's on-screen keyboard and moves it to the bottom of
the touch screen. It selects the keyboard viewer's text input source, as the
Input menu's "Show Keyboard Viewer" does. `midas keyboardtest` shows it for
three seconds and reports what it found. If nothing appears on your macOS,
use the Accessibility Shortcut instead: in System Settings > Accessibility >
Shortcut, select only Accessibility Keyboard, then set
`"edge-bottom": "option+cmd+f5"`.

`call-window` brings the focused window to the touch screen: it moves the
window onto it, shrinks it if it is bigger than the screen's usable area,
centres it and raises it. Full-screen windows are left alone.

`run --dry-run` prints each gesture with the action it would trigger.
`midas modeprobe` checks whether a panel can be switched to multi-finger
reports.

## Tuning with the bench

`midas bench` replays touches through the gesture engine without posting
anything. It reports, for each kind of gesture, how many came out as meant,
and what the others became. For scrolls it also reports the delay before
scrolling starts, jumps, backward steps and missed flings.

1. Record one kind of gesture per file. Pause about half a second between
   gestures, so the bench can tell them apart:

       .build/release/midas run --dry-run --record scroll_1.jsonl

   Start each file name with what the touches were meant to be: `tap`,
   `double-click`, `drag`, `scroll`, `rightclick`, `zoom-in`, `zoom-out`, `rotate`, `long-press`, or a gesture name such as
   `three-swipe-up`. Stop with Ctrl-C.
2. Score them, and try a grid of settings:

       .build/release/midas bench scroll_1.jsonl tap_1.jsonl --sweep

With no recordings, the bench simulates gestures on a panel model whose
quirks (dropouts, echoes after a lift, glitches) are guesses. With
recordings, it measures those quirks, prints them, and fits the model to
them. `--synthetic n` adds n simulated gestures of each kind to the
recordings.

The sweep varies `landingWindow`, `holdDelay` (seconds before a resting
finger presses), `slop` (points a finger moves before it counts as moving),
`scrollSmoothing` and `swipeDistance` (points of travel that make a three-,
four- or five-finger swipe). It keeps `liftEcho` (seconds after a lift in
which a finger seen again at the same spot is ignored; default 0, off, since
the MP161E6T sends no such echoes) and `maxStep` (points per frame beyond which
a jump is a glitch) as configured. Each of these can be set in the config
file. The defaults (landing window 0.06 s, hold 0.25 s, slop 5, smoothing
0.6, swipe distance 60) come from sweeps over recordings of the MP161E6T.

## Permissions

- **Accessibility**, to post pointer events. `run` asks for it the first time.
- **Input Monitoring**, if macOS refuses to open the device. `run` says so.

Grant them to the terminal you run it from. The login item runs its own copy
of the binary, which needs both permissions itself (see below).

## Menu bar

`run` puts a hand with a gold fingertip in the menu bar (`--no-menu` leaves it out). From it:

- **Pause Touch** ignores the panel, for wiping the screen; the icon shows a
  crossed-out hand while paused.
- Switch features on and off: one-finger scroll, pinch to zoom, rotate, long
  press for right click, hiding the pointer, returning the pointer, touch
  feedback. Each switch is written to the config file.
- **On-Screen Keyboard** shows or hides the keyboard, as the `keyboard` action.
- **Open Config File** (it is created with the defaults if missing) and
  **Reload Config**.
- **Open Privacy Settings**, shown with a warning icon while a permission is
  missing.
- **Quit Midas Well**. The login item does not restart it until the next login.

`run` also reloads the config by itself within a second of the file changing,
whether the menu or an editor changed it. A file that does not parse leaves
the running settings as they were, and the menu shows the error. Settings
written from the menu are saved with their keys sorted.

## Run at login

You've read this far, midas well install it.

```
midas install     # copy the binary, add a LaunchAgent, start it now
midas uninstall   # stop it and remove both
```

`install` copies the binary to `~/Library/Application Support/midas/` and
adds `~/Library/LaunchAgents/local.midas.plist`, which runs
`midas run --wait` at login and again whenever it stops. Options after
`install` are passed to `run`, for example `midas install --display 2`.
With `--wait`, a missing display or permission is waited for. The log is
`~/Library/Logs/midas.log`.

In System Settings > Privacy & Security, add the copied binary under both
Accessibility and Input Monitoring.

**After rebuilding**, run `install` again and grant both permissions again.
macOS ties them to the exact binary, unless it is signed with a certificate.
Remove the old midas entry with the minus button before adding the new one:
switching it off and on is not enough. Until then touches do nothing, and the
menu bar item shows a warning.

To keep the permissions across rebuilds, make a code signing certificate in
Keychain Access (Certificate Assistant > Create a Certificate, type Code
Signing) and sign each build before installing it:

```
codesign -f -s "<certificate name>" -i local.midas .build/release/midas
```

`uninstall` leaves the config file and the log. (Even Midas asked for his touch
to be taken away.)

## Known limits

Not everything it touches turns to gold.

- These are pointer events, not touch events. Apps see a pinch or a twist as the
  trackpad's magnify or rotate gesture, but no other multi-touch data reaches them.
- The 90° and 270° rotation mappings are unchecked; `--rotate` overrides them.
- Panels that spread one frame over several HID reports (hybrid mode) are only
  handled for up to as many fingers as fit in one report.

## Licence

[MIT](LICENSE)
