## Read this first

Snakekeys is **unofficial**. Razer does not make, endorse, or support it.

It writes to your keyboard's own memory, and it comes with no warranty. It has been tried on one model only, the
**Razer Huntsman V3 Pro Tenkeyless** (`1532:02a7`).

## Install

Download the `.AppImage` file below, make it executable, and run it:

```sh
chmod +x Snakekeys-*-x86_64.AppImage
./Snakekeys-*-x86_64.AppImage
```

Before the first run, allow your user to open the keyboard. Save
[`70-snakekeys.rules`](https://github.com/da-z/snakekeys/blob/main/packaging/70-snakekeys.rules), then run:

```sh
sudo install -m 644 70-snakekeys.rules /etc/udev/rules.d/
sudo udevadm control --reload
sudo udevadm trigger --subsystem-match=usb --attr-match=idVendor=1532
```

The app runs on **Linux x86_64 only** and needs glibc 2.35 or newer and a Wayland session.

`snakekeysctl-*.tar.gz` holds the command-line tool alone, which needs no desktop. `SHA256SUMS` has the checksums of
both files. The [README](https://github.com/da-z/snakekeys#readme) has the details.
