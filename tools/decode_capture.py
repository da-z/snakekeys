#!/usr/bin/env python3
"""Print the Razer command frames in a usbmon capture of a keyboard (needs tshark).

usage: decode_capture.py capture.pcapng [--device N] [--from EPOCH --to EPOCH] [--lighting] [--replies]

Every frame is 90 bytes on the control endpoint: status, transaction, remaining(2), protocol, size, class, command,
arguments (see docs/protocol.md). By default only host-to-keyboard writes are shown, each distinct frame once, and the
streamed lighting frames (class 0x0f command 0x03) are left out.
"""
import argparse, subprocess, sys

ap = argparse.ArgumentParser()
ap.add_argument("file")
ap.add_argument("--device", type=int, default=0, help="USB device address (lsusb); default: every device")
ap.add_argument("--from", dest="t0", type=float, default=0.0, help="epoch seconds")
ap.add_argument("--to", dest="t1", type=float, default=1e18)
ap.add_argument("--lighting", action="store_true", help="also show lighting frames (class 0x0f)")
ap.add_argument("--replies", action="store_true", help="also show the keyboard's replies")
a = ap.parse_args()

flt = "usb.transfer_type==2 && usbhid.data" + (f" && usb.device_address=={a.device}" if a.device else "")
out = subprocess.run(["tshark", "-r", a.file, "-Y", flt, "-T", "fields", "-e", "frame.time_epoch",
                      "-e", "usb.endpoint_address.direction", "-e", "usbhid.data"],
                     capture_output=True, text=True, timeout=600, stdin=subprocess.DEVNULL).stdout
seen, first = set(), None
for line in out.splitlines():
    p = line.split("\t")
    if len(p) < 3 or not p[2]:
        continue
    t, direction, raw = float(p[0]), p[1], bytes.fromhex(p[2])
    if not (a.t0 <= t <= a.t1) or len(raw) < 8:
        continue
    if direction != "0" and not a.replies:
        continue
    if raw[6] == 0x0F and not a.lighting:
        continue
    key = (direction, raw[6], raw[7], raw[8:8 + raw[5]])
    if key in seen:
        continue
    seen.add(key)
    first = first or t
    print("%8.2f %s c%02x:%02x size=%-3d %s" % (t - first, "<-" if direction == "1" else "->", raw[6], raw[7], raw[5],
                                                raw[8:8 + min(raw[5], 80)].hex()))
