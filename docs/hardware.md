# Hardware notes

What is known about panels Midas Well has been used with, and how to get a new
one going. Reports about other panels are welcome.

## If macOS sees no touch screen

`midas probe` lists HID devices and marks touch controllers. If yours is
missing, macOS has nothing to read yet:

1. Look for a touch or USB setting in the monitor's on-screen menu. On the MSI
   below, touch is off until it is switched on there.
2. Try another USB-C cable that carries data, and the monitor's other port.
3. Connect the monitor to the Mac directly, not through a hub or another
   monitor.

Leave `midas probe --watch` running meanwhile. A line that starts with
`+ TOUCH` means the controller has appeared.

An "Accessory Not Supported" alert may have nothing to do with the panel. macOS
shows it for any USB-C device that fails to enter an alternate mode, including
one behind another monitor's hub.

## MSI MP161E6T

USB ID `3632:0503`, product name "istaric". Two interfaces:

- a multi-touch digitizer (page 0x0D, usage 0x04): report 0x22, 5 contacts per
  report, X and Y from 0 to 32767;
- an absolute mouse (page 0x01, usage 0x02): report 0x23, buttons, wheel, X and
  Y from 0 to 32767.

It starts in mouse mode, where only the mouse interface sends reports. macOS
applies those to whichever display the pointer is on, so without a driver a
touch often lands on the wrong screen.

The digitizer declares a Device Mode feature (report 3, usage 0x52), but
ignores a write to it unless feature report 2 (Contact Count Maximum) has been
read first. That is the order Windows uses. `midas modeprobe` measured the
reports sent while touching:

| Step | Touch reports | Mouse reports |
|---|---|---|
| no change | 0 | 173 |
| write mode 2 | 0 | 168 |
| read feature 2, then write mode 2 | 308 | 0 |

Reading report 3 returns an unrelated USB string descriptor, so the current
mode cannot be read back. The mode lasts until the panel resets. `midas run`
sets it when the panel attaches, sets it again if mouse reports come back, and
writes mode 0 on exit.

The panel often misses the second finger of a light two-finger touch, which is
why one finger scrolls by default. It sometimes reports a lifting finger back
at its starting point; `maxStep` filters that out.

## Adding a panel

Panels that follow the Windows precision-touch layout should work without
changes. If yours does not:

    midas probe
    midas modeprobe     # which way of switching to multi-touch works
    midas dump          # raw reports from every interface

and open an issue with the output.
