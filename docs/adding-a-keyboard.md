# Adding a keyboard

A model is a `DeviceModel` in `SnakekeysKit/Sources/SnakekeysKit/DeviceModel.swift`: its name, USB ids (lowercase hex, as
`lsusb` shows them) and its key layout. Everything else is shared, so the work is checking that the shared protocol
holds on your keyboard.

## 1. See what it answers

Install the udev rule for your ids (add a line to `packaging/70-snakekeys.rules`), then, with the keyboard connected:

```sh
python3 tools/dump_readable.py before.json     # needs pyusb; edit VID/PID in tools/razer_probe.py first
```

and compare with [docs/protocol.md](protocol.md): `00:82` should return a serial number, `05:85 <id>` names, `02:8F`
the key map. Start with reads only. A command that is not supported answers status 5 or 3.

## 2. Make the layout

`02:8F 00 01 <start>` lists the keys the keyboard knows, with their indices. Put each key you want to draw in a
`LayoutKey` (index, label, x, y and width in key units; see `Layout.swift`), and add the model to
`DeviceModel.supported` with that layout, so that `snakekeysctl` finds the keyboard. Then check every index by reading its
actuation (`snakekeysctl get <profile> <label>`, with the key's label as in your layout): a key that is not an actuation
key answers status 3 and should not be in the layout.

## 3. Check each feature against the real keyboard

Write a value, read it back, and put it back. The README's table lists what to try: actuation (`02:19` / `02:99`),
rapid trigger (`02:1A` / `02:9A`), continuous (`02:20` / `02:A0`), snap tap (`02:21` / `02:A1`), profiles (`05:84`,
`05:04`, `05:85`), lighting (`0F:02`, `0F:82`, brightness). Differences matter: the Huntsman V3 Pro TKL rejects wave
direction 0, for example, and OpenRazer's tables for other models say where others differ.

## 4. Add it

Add the ids to the udev rule (`packaging/70-snakekeys.rules`), add a test with the exact bytes of anything that differs, and say in the README which features you checked.
If a command differs, make it a property of the model rather than a branch in the shared code.
