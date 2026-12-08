#!/usr/bin/env python3
"""Dump what the keyboard answers to the command ids 0x80-0xFF of classes 0, 2, 3 and 5, as JSON.

Ids with the high bit set are the reads of the command without it. That is a pattern seen in USB captures, not a
promise: this script only sends such ids with short all-zero-ish arguments and keeps the answers the keyboard accepts
(status 2). Run it twice, before and after changing a setting (an Fn hotkey, Synapse), and diff the two files to find the
command that carries the setting.

usage: python3 dump_readable.py out.json      (needs pyusb; as root, or with the udev rule installed)
"""
import json
import sys

from razer_probe import Dev

if len(sys.argv) != 2:
    sys.exit(__doc__)

keyboard = Dev()
answers = {}
for command_class in (0, 2, 3, 5):
    for command in range(0x80, 0x100):
        for args in ("0000", "0100", "0300", "010000"):
            reply = keyboard.xfer(command_class, command, bytes.fromhex(args), retries=15)
            if reply[0] == 2:
                answers[f"{command_class:02x}:{command:02x}:{args}"] = reply[8:8 + min(reply[5], 80)].hex()
keyboard.close()
json.dump(answers, open(sys.argv[1], "w"), indent=0, sort_keys=True)
print(len(answers), "answers written to", sys.argv[1])
