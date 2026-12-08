#!/bin/sh
# Lets the logged-in user talk to the supported keyboards without root (a udev "uaccess" rule). Needs sudo.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
sudo install -m 644 "$here/70-snakekeys.rules" /etc/udev/rules.d/70-snakekeys.rules
sudo udevadm control --reload
sudo udevadm trigger --subsystem-match=usb --attr-match=idVendor=1532
echo "Done. Unplug and replug the keyboard if a program still cannot open it."
