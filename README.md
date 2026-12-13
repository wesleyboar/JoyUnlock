# JoyUnlock

Gives a lone Nintendo Switch Joy-Con back its **L, ZL, R, ZR and stick press** on macOS.

macOS's game controller framework shows a single Joy-Con as a sideways controller and drops those buttons, so apps that read controllers through it (InputConfig, for example) never see them. The Joy-Con still sends them in its raw HID reports. JoyUnlock reads those reports and holds a keypad key for as long as each button is held. Map the keys to whatever you like in a remapper: InputConfig's keyboard rows, Karabiner-Elements, BetterTouchTool and so on.

JoyUnlock acts only while exactly one Joy-Con is connected. With both connected, macOS joins them into "Joy-Con (L/R)" and passes these buttons on itself, so JoyUnlock stays quiet and nothing fires twice.

## Keys

| Button | Key | macOS key code | HID usage |
|---|---|---|---|
| L (left Joy-Con) | keypad `*` | 0x43 | 85 |
| ZL (left Joy-Con) | keypad `/` | 0x4B | 84 |
| R (right Joy-Con) | keypad `-` | 0x4E | 86 |
| ZR (right Joy-Con) | keypad `+` | 0x45 | 87 |
| Left stick press | keypad `.` | 0x41 | 99 |
| Right stick press | keypad `=` | 0x51 | 103 |

They're keypad keys, so a keyboard without a number pad never sends them, and they aren't digits, which dictation and other apps may read. Have your remapper block them from reaching apps (in InputConfig, a keyboard row with "Block" on). To change them, edit `Button` in `main.swift` and this table.

## Install

Needs the Xcode command line tools (`swiftc`).

```bash
./install.sh
```

This builds JoyUnlock into `~/Library/Application Support/JoyUnlock/`, signs it ad hoc, and runs it at login as the LaunchAgent `local.accessibility.joyunlock`. The log is `~/Library/Logs/JoyUnlock.log`.

Then, in **System Settings → Privacy & Security**, turn on **JoyUnlock** under:

- **Input Monitoring**, to read the Joy-Con
- **Accessibility**, to send keys

Run `./install.sh` again to restart it. macOS ties both permissions to the exact build, so after changing `main.swift` and reinstalling, allow the new build again. Running `install.sh` with no changes keeps the build and the permissions.

To remove it:

```bash
./install.sh uninstall
```

## How it works

A lone Joy-Con, connected over Bluetooth, sends input report `0x3F` (simple HID mode) when a button changes. Byte 2 holds L or R (bit 6), ZL or ZR (bit 7), the left stick press (bit 2) and the right stick press (bit 3). JoyUnlock also reads the full-mode report `0x30`, in case macOS switches the Joy-Con to it. The report bits were checked on a pair of Joy-Cons, each connected alone, in December 2026.

When a Joy-Con connects or disconnects, JoyUnlock lets go of any key it holds.
