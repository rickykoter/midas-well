import CoreGraphics
import Foundation

let usage = """
Midas Well - use an external USB touch screen as a pointer on macOS

  midas probe [--watch]     List HID devices and mark touch controllers.
                               --watch keeps running and prints devices as
                               they come and go. Exits 1 if none is found.
  midas displays            List displays with their IDs and bounds.
  midas run [options]       Read the touch screen and post pointer events.
      --display <name|id>      Display the panel belongs to. Default: "display"
                               in the config, else the only external display.
      --device <vid:pid>       Hex IDs of the touch controller. Default: any
                               HID touch screen (usage page 0x0D, usage 0x04).
      --rotate <0|90|180|270>  Panel rotation. Default: the display's rotation.
      --no-seize               Share the device instead of opening it exclusively.
      --dry-run                Print the events instead of posting them.
      --verbose                Print every touch frame.
      --keep-mode              Do not switch the panel to multi-touch mode.
      --config <file>          Gesture actions (default: ~/.config/midas/gestures.json).
      --record <file>          Also save every touch frame to the file, for bench.
      --no-menu                No menu bar item.
      --wait                   Wait for a missing display or permission instead
                               of failing; used by the login item.
  midas gestures [--init]   List gestures and their actions. --init writes
                               the defaults to the config file to edit.
  midas modeprobe           Try each way of switching the panel to
                               multi-touch while you touch it, and report
                               which one makes it send multi-finger reports.
  midas dump [--mode <n>]   Print raw input reports from every interface of
                               the touch screen. --mode writes its Device Mode
                               first (0 mouse, 2 multi-touch).
  midas bench [recordings...] [--sweep] [--synthetic n] [--seed n] [--verbose]
                               Replay recorded or simulated touches through the
                               gesture engine and score the result: wrong
                               gestures, scroll delay, jumps, missed flings.
                               A recording's file name starts with what the
                               touches were meant to be (scroll_1.jsonl,
                               tap.jsonl, three-swipe-up.jsonl). --sweep tries
                               a grid of settings and prints the best.
  midas selftest            Check the gesture logic without hardware.
  midas install [run options]
                               Run `midas run --wait` at login, and again if
                               it stops or the display is replugged (a
                               LaunchAgent). --wait keeps retrying while the
                               display or a permission is missing.
  midas uninstall           Remove the login item.
  midas keyboardtest [--display <name|id>]
                               Show the on-screen keyboard for a few seconds,
                               then hide it: checks that the keyboard gesture works.
  midas pinchtest [--keys|--rotate]
                               Zoom in, then out, at the mouse pointer, as a
                               pinch would: checks that zoom events work.
                               --rotate turns and turns back instead.
"""

// MARK: - entry

switch args.first {
case "probe":
    args.removeFirst()
    probe(watch: flag("--watch"))
case "displays":
    for d in allDisplays() {
        print("\(d.id)  \(d.name)  \(CGDisplayBounds(d.id))  rotation \(Int(CGDisplayRotation(d.id)))")
    }
case "run":
    args.removeFirst()
    run()
case "gestures":
    args.removeFirst()
    gestures()
case "modeprobe":
    modeprobe()
case "dump":
    args.removeFirst()
    dump()
case "bench":
    args.removeFirst()
    bench()
case "selftest":
    selftest()
case "install":
    args.removeFirst()
    do { try LoginItem.install(extraArgs: args) } catch { fail("\(error)") }
    print("""
    Installed: Midas Well now runs at login, and again whenever it stops.
      Binary: \(LoginItem.binaryPath)
      Log:    \(LoginItem.logPath)
    It needs its own permissions, and needs them again after every rebuild. In System Settings > Privacy & Security,
    add the binary above under both Accessibility and Input Monitoring (press
    cmd+shift+G in the file picker and paste the path). If an older midas is already listed, remove it
    with the minus button first: switching it off and on is not enough. Until both are
    granted, the menu bar item says which one is missing.
    """)
case "uninstall":
    do { try LoginItem.uninstall() } catch { fail("\(error)") }
    print("Uninstalled: Midas Well no longer runs at login.")
case "keyboardtest":
    args.removeFirst()
    keyboardtest()
case "pinchtest":
    args.removeFirst()
    pinchtest()
default:
    print(usage)
    exit(args.isEmpty || args.first == "--help" || args.first == "-h" ? 0 : 2)
}
