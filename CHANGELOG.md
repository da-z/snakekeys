# Changelog

All notable changes to Snakekeys are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/). The `VERSION` file holds the current number.

## [0.6.0] - 2026-12-08

### Added
- Selected keys blink white on the keyboard.

### Changed
- On Factory Default, which the keyboard locks, the actuation, rapid trigger, and lighting effect controls are
  disabled. Brightness stays available.

## [0.5.0] - 2026-12-08

First public release. It supports the Razer Huntsman V3 Pro Tenkeyless (`1532:02a7`) only.

### Added
- `SnakekeysKit`, a library for the keyboard's vendor protocol over usbfs (no libusb). It covers per-key actuation,
  rapid trigger, continuous rapid trigger, snap tap, profile names, colors and switching, lighting effects, and
  brightness.
- `snakekeysctl`, a command-line tool built on the library.
- An app with profile tabs, a drawing of the keyboard that shows each key's actuation point, and panels for actuation,
  rapid trigger, snap tap, and lighting. It follows the keyboard's Fn profile hotkeys and shows the current lighting. Only one copy of
  it runs at a time.
- A device table (`DeviceModel`) for adding other keyboards, and documentation of the protocol and how it was found.
- Release downloads for Linux x86_64 with glibc 2.35 or newer: an AppImage of the app, and `snakekeysctl` on its own.
