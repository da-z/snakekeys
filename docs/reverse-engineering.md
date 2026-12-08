# How the protocol was found

All of it from watching the USB bus while Razer Synapse 4 changed one setting at a time, and from trying commands on the
real keyboard. Nothing was decompiled.

## Tools

- `tools/capture_usb.sh` captures a USB bus with `usbmon` and `tshark` (full packets).
- `tools/decode_capture.py` prints the 90-byte Razer frames in a capture, each distinct frame once.
- `tools/dump_readable.py` dumps every read-only command the keyboard answers, as JSON, to diff before and after a change.
- `tools/razer_probe.py` sends one frame from Python, for trying commands.

## Method

1. **Get Synapse talking to the keyboard** where it cannot disturb your system: a Windows VM with the keyboard passed
   through (the `usb-host` device of QEMU, which hands the USB device to the guest) works. Synapse installs itself when it
   sees the keyboard and runs without a Razer account ("continue as guest").
2. **Capture one change at a time**, with a timestamp for each click, then print the frames in that window with
   `decode_capture.py --from … --to …`. Most of what Synapse sends is lighting (class `0x0F`); the settings are class 2
   (tables, flags), class 5 (profiles) and class 0.
3. **Find the units** by changing a value twice: the bytes that move by a fixed ratio are the value. (Actuation is
   millimetres × 16380: 2.0 mm and 3.6 mm differ by exactly the ratio 1.8.)
4. **Find the reads.** A write `N` often has a read `N | 0x80` that answers with the same record, as long as the request
   has the record's length. `dump_readable.py` before and after a change finds the read that carries a setting: that is
   how the active profile (`05:84`) was found, by switching with Fn.
5. **Verify on the keyboard**: write, read back, restore. Mark a finding *verified* only after that.

## Cautions

- Synapse tracks the profiles it wrote. When the keyboard differs it asks "keyboard or Synapse?": choose the keyboard,
  or it writes its copy back.
- A capture holds the keyboard's serial number. Share decoded frames, not captures.
- Opening Synapse can switch the keyboard's active profile and rewrite the stored tables it knows. Note the state first.
