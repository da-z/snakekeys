#!/bin/sh
# usage: capture_usb.sh <bus> <name> <seconds> [outdir]
# Full-packet usbmon capture of one USB bus into <outdir>/<name>.pcapng (default: ./captures). Needs root and tshark;
# the capture holds the keyboard's serial number, so do not publish it as it is.
# Find the bus with `lsusb -d 1532:`; load the module with `modprobe usbmon`.
bus="$1"; name="$2"; secs="$3"; out="${4:-captures}"
mkdir -p "$out"
timeout "$secs" tshark -q -i "usbmon$bus" -s 512 -F pcapng -w - > "$out/$name.pcapng" 2>/dev/null
