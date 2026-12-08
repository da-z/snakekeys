# Contributing

Snakekeys is small and readable on purpose. The most useful contributions, in order:

1. **Another keyboard.** See [docs/adding-a-keyboard.md](docs/adding-a-keyboard.md). A model is a few lines plus a layout,
   and a note of what you checked on the real hardware.
2. **A protocol detail** you found out: add it to [docs/protocol.md](docs/protocol.md) with how you know (read back from
   the keyboard, seen in a capture, or taken from OpenRazer), and mark it *verified* only if you saw it work.
3. **A feature** from the README's "not yet" list. Open an issue first so work is not doubled.

## Ground rules

- **Only claim what you checked.** A behaviour is verified when you wrote it to a keyboard and read it back or saw it
  happen. Everything else is "from a capture" or "assumed", and says so.
- **Be careful with the keyboard's memory.** New write commands need a way to restore the old state, and a note in the
  pull request of what was tried on which model. Prefer commands Synapse itself sends, with the arguments it sends.
- **Tests without hardware.** `SnakekeysKit` tests use a stand-in transport and byte sequences from real traffic. A new
  command gets one test with the exact bytes. `swift test` in `SnakekeysKit` must pass.
- **No captures.** A USB capture holds the keyboard's serial number and Razer's own traffic. Send the decoded frames
  (`tools/decode_capture.py` prints them), not the file.
- **No code from Razer software** and none decompiled from it. The protocol comes from watching the bus and from
  OpenRazer's documentation of the same hardware family; say which when you add something.
- Commit messages say what changed and why, in the imperative. No generated attribution lines.

## Working on it

```sh
git submodule update --init                       # Ooidget, which the app needs
(cd SnakekeysKit && swift test)                   # library and CLI, no keyboard needed
(cd SnakekeysApp && ./build.sh snapshot out/)     # the screens drawn into PNGs with sample data: no window, no keyboard
```

To make a release, update `VERSION` and `CHANGELOG.md`, then push a tag such as `v0.5.0`. The `Release` workflow builds
the downloads and publishes them with the notes in `packaging/release-notes.md`.

The snapshot is how to check the UI without opening a window. The first snapshot after an edit may show the previous
build: run it twice.
