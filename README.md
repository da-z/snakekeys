# Snakekeys

Snakekeys configures Razer analog keyboards on Linux, including per-key actuation, rapid trigger, snap tap, profiles, and lighting. It includes a native desktop app, a command-line tool, and a Swift library, and it works without Razer software or a kernel driver.

> **Unofficial.** Snakekeys is not made, endorsed, or supported by Razer. Razer, Huntsman, Synapse, and Chroma are trademarks of Razer Inc. The protocol was worked out for interoperability by reading USB traffic from the author's own keyboard. No Razer code is used or included.

![The Snakekeys app showing the actuation point of every key, with the spacebar selected](docs/screenshot.png)

## Status

Snakekeys works on the **Razer Huntsman V3 Pro Tenkeyless** (`1532:02a7`), which is the only keyboard it has been tested on. Other models in the same family (V3 Pro, V3 Pro Mini, and 8KHz models) probably share the protocol, but they are not supported until someone checks them. See [docs/adding-a-keyboard.md](docs/adding-a-keyboard.md) for how to add a keyboard.

| Feature | Details |
|---|---|
| Actuation | Read and write per key (0.1 to 4.0 mm) on any stored profile except the locked Factory Default |
| Rapid trigger | Turn on or off per key, set press and release sensitivity (0.1 to 1.0 mm), and toggle continuous mode per profile |
| Snap tap | Turn on or off and choose which two keys it uses |
| Profiles | List profiles with their names and LED colors, switch the active profile on the keyboard, and follow the Fn hotkeys |
| Lighting | Static, breathing, color cycle, rainbow wave (both directions), wheel, reactive, starlight, and off. Also sets brightness and shows the current effect |
| Finding keys | Selected keys blink white on the keyboard three times, and then your lighting returns. If a key ever stays lit, press a profile hotkey such as Fn+Home |
| Not yet | Creating or renaming profiles, key remapping, macros, Hypershift, and the other snap tap modes |

**Risk:** Snakekeys writes to the keyboard's memory. Nothing it does has damaged a keyboard, but there is no warranty (see [LICENSE](LICENSE)). Razer Synapse can restore the keyboard to a known state, and so can the keyboard's built-in presets (Fn+Home and the other profile hotkeys).

## Install

Download the AppImage from the [releases page](https://github.com/da-z/snakekeys/releases/latest). It runs on Linux
x86_64 with glibc 2.35 or newer and a Wayland session.

```sh
chmod +x Snakekeys-*-x86_64.AppImage
./Snakekeys-*-x86_64.AppImage                  # the app
./Snakekeys-*-x86_64.AppImage ctl profiles     # the command-line tool
```

The graphics and font libraries come from your desktop and are not bundled. Before the first run, install the
[udev rule](packaging/70-snakekeys.rules) so that your user account can open the keyboard:

```sh
sudo install -m 644 70-snakekeys.rules /etc/udev/rules.d/
sudo udevadm control --reload
sudo udevadm trigger --subsystem-match=usb --attr-match=idVendor=1532
```

Each release also has `snakekeysctl` on its own, for systems without a desktop.

## Build from source

To build and run the desktop app, you need:

- Linux with a Wayland session (the window is drawn by [Ooidget](https://ooidget.org), which uses Wayland)
- A supported USB keyboard from the list above
- Swift 6.4 or newer (Ooidget requires 6.4 or newer. The library and `snakekeysctl` alone build with Swift 6.0.)
- CMake, Node, `pkg-config`, and the libraries listed in [ooidget-native](https://github.com/Ooidget/ooidget-native)

The three Ooidget libraries are git submodules in `libs/`, so clone with `--recursive`:

```sh
git clone --recursive https://github.com/da-z/snakekeys
```

To build against other Ooidget checkouts, set `OOIDGET_DIR` to the directory that holds all three.

Run the udev installer once so your user account can open the keyboard without root, then build and run the app:

```sh
snakekeys/packaging/install-udev.sh        # once: lets your user open the keyboard without root
cd snakekeys/SnakekeysApp
./build.sh                                 # builds the Ooidget host library, then the app
./build.sh run                             # or ./build.sh install to add it to your applications menu
```

The command-line tool and library need only Swift (6.0 or newer):

```sh
cd snakekeys/SnakekeysKit
swift test                                 # no keyboard needed
swift run snakekeysctl profiles
```

To build the AppImage yourself, run `packaging/appimage.sh`. It also needs `patchelf`, `objdump`, `curl`, and `file`,
and the result runs only on systems with a glibc at least as new as yours.

## The command line

```sh
snakekeysctl info                                # model, serial number, and active profile
snakekeysctl profiles                            # profiles and how their actuation values are spread
snakekeysctl get 1 space                         # actuation of one key on profile 1 (omit the key to read every key)
snakekeysctl set 1 3.0 space                     # set spacebar to 3.0 mm on profile 1
snakekeysctl rapid 1 on 0.2 0.3 w a s d          # rapid trigger on W A S D (release 0.2 mm, press 0.3 mm)
snakekeysctl continuous 1 on                     # continuous rapid trigger for profile 1
snakekeysctl snaptap on                          # turn snap tap on
snakekeysctl light spectrum keep                 # set lighting ("keep" also stores it on the keyboard)
snakekeysctl brightness 60 keep                  # set brightness to 60% ("keep" also stores it on the keyboard)
```

Profile 0 is Factory Default. Synapse shows it as locked, and Snakekeys never writes to it.

Only one program can use the keyboard at a time, so the app runs as a single instance. Opening it again from your app
launcher brings the window you already have to the front. Close the app before running `snakekeysctl`, and make sure Razer Synapse (for example, in a VM) is not using the keyboard.

## How it works

The keyboard accepts 90-byte Razer reports on its vendor USB interface. [docs/protocol.md](docs/protocol.md) lists the commands for per-key tables, profiles, snap tap, and lighting. [docs/reverse-engineering.md](docs/reverse-engineering.md) explains how they were found and how to find more.

- `SnakekeysKit`: the Swift library with a frame codec, a usbfs transport (no libusb), the per-key tables, and the supported device list. Its tests use byte sequences from real captures and run without a keyboard.
- `snakekeysctl`: the command-line tool, a thin layer over the library.
- `SnakekeysApp`: the Ooidget app, with its screen and components in `UI/src` and its logic in `Sources`.
- `tools/`: scripts for capturing and decoding USB traffic.

It is safe to use Snakekeys on a profile that has other settings it does not show, because a write only touches the keys it lists.

## Contributing

Support for another Razer keyboard, corrected protocol details, and features from the "not yet" list are all welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).

Do not post raw USB captures because they contain the keyboard's serial number.

## License

Snakekeys is licensed under the MIT License (see [LICENSE](LICENSE)). Ooidget is also licensed under the MIT License.
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) lists what else the AppImage contains.
