# Protocol of the Razer Huntsman V3 Pro TKL (1532:02a7)

What Snakekeys speaks to the keyboard, as found by reading USB captures of Razer Synapse 4 and by trying commands on
the real keyboard. Everything marked **verified** was read back from, or seen working on, a Huntsman V3 Pro TKL.
Other models of the same family probably share most of it; nothing here is checked on them.

## Transport

- USB interface **3** (HID class, no kernel driver bound, so there is no hidraw node), control endpoint 0.
- Write a frame: `SET_REPORT` (bmRequestType `0x21`, bRequest `0x09`, wValue `0x0300`, wIndex `3`, 90 bytes).
- Read the reply: `GET_REPORT` (`0xA1`, `0x01`, wValue `0x0300`, wIndex `3`, 90 bytes), repeated while its status is
  *busy*. Snakekeys waits 10 ms before the first read.
- Open it with usbfs (`/dev/bus/usb/BBB/DDD`), claim interface 3, and release it when done: **only one program can hold
  the interface**, so Snakekeys, `snakekeysctl` and Synapse cannot run at once.

## Frame

```
byte  0     status   0 new, 1 busy, 2 ok, 3 failed, 4 timeout, 5 unsupported (replies)
      1     transaction id (any)
      2-3   remaining packets (0)
      4     protocol (0)
      5     size of the arguments
      6     command class
      7     command id
      8-87  arguments (up to 80 bytes)
      88    checksum: XOR of bytes 2..87
      89    0
```

Commands with the high bit set (`id | 0x80`) are the reads of the command without it. A read returns as many
argument bytes as the request had, filled in: ask for the whole record to get the whole record. **verified**

## Profiles (class 5)

A profile is a set of per-key tables plus a name and an LED colour. Profile **ids** are slot + 2: id 2 is slot 0
(Factory Default, locked), 3 FPS Rapid Trigger, 4 Analog WASD, 5 Racing, 6 High Sensitivity; id 7 and up are free for
profiles of your own. Id 1 is "the last-used Synapse profile" and has no table of its own. **verified**

| Command | Arguments | Meaning |
|---|---|---|
| `05:84` | `00 00` → `id …` | the profile the keyboard is running now; changes when Fn+Home, Fn+PgUp, … are pressed **verified** |
| `05:04` | `id` | run that profile (what the Fn hotkeys do); read `05:84` back to check **verified** |
| `05:85` | `id` + 68 zero bytes → `id FA <16-byte GUID> <UTF-8 name, zero padded>` | the profile's name (renamed profiles show their new name) **verified** |
| `05:8C` | `id 00 00 00` → `id r g b` | the profile's LED colour **verified** |
| `05:88`, `05:08` | `id <offset:2> 00 …` | 256-byte profile blob in 64-byte pages: GUID, name, hashes (Synapse writes it; Snakekeys does not) |

## Per-key tables (class 2)

Keys are addressed by a **key index**, not a HID usage; see [Key indices](#key-indices).

### Actuation

`02:19` writes, `02:99` reads. Arguments: `00 <table> { key reset(2) actuation(2) }…` with 15 entries per frame at most.

- Distances are **millimetres × 16380**, big-endian 16 bit: 1.2 mm = `4CC8`, 2.0 mm = `7FF8`, 4.0 mm = `FFF0`.
- `reset` is `actuation − 1638` (0.1 mm) in everything Synapse writes.
- A write changes only the keys it lists. **verified**
- Read: send `00 <table> <key> 00 00 00 00` (7 bytes) and the reply carries `reset` and `actuation`. **verified**
- `table` is the profile id (2…), or `01` for the "live" table that Synapse also writes. **The live table is not what
  the keys use**: switching profiles with Fn leaves it alone; the keyboard runs the stored table of its active
  profile. Write the stored table, and the keys follow at once. **verified**
- Range seen: 0.1 mm to 4.0 mm.

### Rapid trigger

`02:1A` writes, `02:9A` reads. Arguments: `00 <table> { key enabled(1) up(2) down(2) }…`, 13 entries per frame at most;
read with an 8-byte request. `up` is the release sensitivity, `down` the press sensitivity, same units as actuation
(0.3 mm = `1332`, range 0.1 to 1.0 mm). **verified**

### Continuous rapid trigger

A per-profile flag: `02:20 <table> <0|1>`, read with `02:A0 <table> 00`. Synapse writes the profile and the live table. **verified**

## Snap tap

`02:21 06 <on> <keyA> <keyB>`, read with `02:A1 06 00 00 00` → `06 <on> <keyA> <keyB>`. The pair is two key indices
(A and D are `1F` and `21`). Reads of ids 0 to 5 return records too, with unclear meaning; Synapse only uses 6. **verified**

## Lighting (class 0x0F)

The standard Razer "extended matrix" commands, as OpenRazer documents them. The backlight is led `05`; `store` is `00`
to show it now and `01` to keep it across unplugging. **Send both**: stored alone, a value is kept but may not show
until the next start. **verified** (a static colour, rainbow wave and brightness were seen on the keyboard)

| Effect | `0F:02` arguments |
|---|---|
| off | `store 05 00 00 00 00` |
| static | `store 05 01 00 00 01 r g b` |
| breathing | `store 05 02 00 00 00` (random) or `store 05 02 01 00 01 r g b` |
| spectrum (colour cycle) | `store 05 03 00 00 00` |
| wave | `store 05 04 <dir> 28 00`, dir **1 or 2**: **0 is rejected** on this keyboard |
| reactive | `store 05 05 00 <speed 1-4> 01 r g b` |
| starlight | `store 05 07 00 <speed 1-3> 00` or `… 01 r g b` |
| wheel | `store 05 0A <dir 1/2> 28 00` |

- While Factory Default is the active profile, `0F:02` is answered with OK but the effect does not change. Brightness
  (`0F:04`) does. A custom frame is still shown. **verified**
- Brightness: `0F:04 store 05 value` (0 to 255), read with `0F:84 01 05 00`. **verified**
- The current effect and its colour: `0F:82 00 05` followed by 7 more bytes returns `00 05 effect dir/speed … r g b`. **verified**
- Custom frame: `0F:03 00 00 <row> 00 15` followed by 22 RGB colors, one command for each of 6 rows, as Synapse
  streams its lighting. `0F:02 00 00 08 00 00 00` shows it. **verified**
- Setting an effect again does not reliably end a custom frame. The command is accepted and `0F:82` reports the effect,
  but the keys often keep the frame. Switching to another profile and back (`05:04`) ends it; set the effect again
  afterwards. **verified** (three times in a row, with color cycle)
- LED grid: Razer's standard rows and columns (`Layout.swift`). Esc `(0,1)`, W `(2,3)` and Space `(5,7)` are
  **verified**; the other keys are assumed.

## Key indices

The keyboard's own key map is readable: `02:8F 00 01 <start>` returns 9 entries of 8 bytes, `<index> 02 02 00 <HID usage>
00 00 00` for ordinary keys (other entry types are remaps: modifier masks, Fn-layer functions). **verified**

For the TKL, the main block's rows are 14 apart: number row `01` (`` ` ``) … `0F` (Backspace); `10` Tab, `11` Q … `1D`;
`1E` Caps, `1F` A … `2B` Enter; `2C` LShift, `2E` Z … `37`, `39` RShift; `3A` LCtrl, `3B` Win, `3C` LAlt, `3D` Space,
`3E` RAlt, `40` RCtrl. Function row: `6E` Esc, `70`…`7B` F1…F12, `7C` PrtSc, `7D` ScrLk, `7E` Pause. Navigation
cluster: columns five apart from `4B` (`4B`/`4C` Ins/Del, `50`/`51` Home/End, `55`/`56` PgUp/PgDn); arrows `4F` Left,
`53` Up, `54` Down, `59` Right. `3F` (Fn) is not an actuation key (a read returns status 3). The same table is
`SnakekeysKit/Sources/SnakekeysKit/Layout.swift`.

## Other commands seen

- `00:82` serial number (ASCII). `02:A1` / `02:21` snap tap (above). `02:1F`, `05:02`, `00:86`, `03:00`: sent by Synapse
  when it switches profile; their meaning is unknown and Snakekeys does not send them.
- Interface 4, feature report 2 write `02 <index> 00`, feature report 3 read (29 bytes): per-key sensor calibration.
  Not used.

## Not known

- A command that lists which profiles exist besides probing ids 2 to 9.
- How to create, rename or delete a profile (Synapse writes the `05:08` blob).
- The other snap tap modes Synapse offers (Last Input, Neutral, Prioritise Left/Right, Compare Level).
- The keyboard's own remapping (Customize tab) and Hypershift layer.
- Everything for other models: ids, layouts, differences in the table formats.
