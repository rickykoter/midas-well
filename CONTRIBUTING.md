# Contributing

Midas Well is a one-person project, and pull requests are not open. You can
still help, or make it your own:

- **Open an issue** for a bug or an idea. Reports about other touch panels are
  especially useful; [docs/hardware.md](docs/hardware.md) says what to include.
- **Fork it.** The [MIT licence](LICENSE) lets you change and share it.
- **Report a security problem** privately, as [SECURITY.md](SECURITY.md) says.

## Working on the code

These notes are for forks as much as for this repository.

    swift build
    .build/debug/midas selftest

The Xcode command line tools are enough. The self-test needs no touch screen;
add a check to `Commands/SelfTest.swift` for any change to how touches are
read.

| Folder in `Sources/midas` | What is in it |
|---|---|
| `Input` | Reading the panel's HID reports; finding its display |
| `Engine` | Turning touches into gestures. No macOS calls, so it can be tested and replayed |
| `Output` | Posting pointer, key, scroll and zoom events; windows and feedback |
| `Config` | The config file and the actions in it |
| `App` | Menu bar item and login item |
| `Bench` | Recordings, simulated touches and scoring |
| `Commands` | One function per command. `Run.swift` connects the parts |

If you change a gesture, compare `midas bench --synthetic 60` before and
after. Do not commit recordings (`*.jsonl`); see [SECURITY.md](SECURITY.md).

Settings for one person's apps or desk belong in the config file, not in the
defaults.
