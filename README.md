# JoyUnlock

Gives Nintendo Switch Joy-Cons on macOS what macOS and controller remappers lack:

- **Unlocked buttons.** A lone Joy-Con gets back its **L, ZL, R, ZR, stick press, Capture and Home**.
- **Modes** (optional). A gesture on a group of buttons starts a mode, and the mode's type says how it ends. For example, tap X/Y/A/B, then press one again and hold, and a "fast" mode stays on while you keep using them.

JoyUnlock never does the job itself. It sends keys, and you map them to whatever you like in a remapper: InputConfig's keyboard rows, Karabiner-Elements, BetterTouchTool and so on.

## Unlocked buttons

macOS's game controller framework shows a single Joy-Con as a sideways controller and drops those buttons, so apps that read controllers through it (InputConfig, for example) never see them. The Joy-Con still sends them in its raw HID reports. JoyUnlock reads those reports and holds a key for as long as each button is held.

This happens only while exactly one Joy-Con is connected. With both connected, macOS joins them into "Joy-Con (L/R)" and passes these buttons on itself, so nothing fires twice.

Default keys:

| Button | Config name | Key | Key name |
|---|---|---|---|
| L (left Joy-Con) | `L` | keypad `*` | `keypad-*` |
| ZL (left Joy-Con) | `ZL` | keypad `/` | `keypad-/` |
| R (right Joy-Con) | `R` | keypad `-` | `keypad--` |
| ZR (right Joy-Con) | `ZR` | keypad `+` | `keypad-+` |
| Left stick press | `LStick` | keypad `.` | `keypad-.` |
| Right stick press | `RStick` | keypad `=` | `keypad-=` |
| Capture (left Joy-Con) | `Capture` | keypad Enter | `keypad-enter` |
| Home (right Joy-Con) | `Home` | keypad Clear | `keypad-clear` |

They're keypad keys, so a keyboard without a number pad never sends them, and they aren't digits, which dictation and other apps may read. Have your remapper block them from reaching apps (in InputConfig, a keyboard row with "Block" on).

## Modes

A mode has:

- **`buttons`**: the group: any of `A`, `B`, `X`, `Y`, `L`, `ZL`, `R`, `ZR`, `LStick`, `RStick`, `Capture`, `Home`.
- **`start`**: the gesture that starts it. So far only `double-tap-hold`: tap a button of the group, then press the same button again within `withinMs` (default 300) and hold.
- **`type`**: how it ends. So far only `sustain`: it stays on while the group is in use, and ends once no button of the group has been held for `timeoutMs`.
- **`keys`**: the key JoyUnlock taps when the mode starts, and the one it taps when it ends.

Modes work on the pair and on a lone Joy-Con, and never hold back a press: the first tap reaches your remapper at once, as usual.

## Config

Optional: `~/Library/Application Support/JoyUnlock/config.json`, or any file given to `install.sh --config <path>` (which runs `JoyUnlock -c <path>`), for example one file several Mac accounts share. Without one, the default keys apply and there are no modes. Both top-level fields are optional; a key not listed under `keys` keeps its default.

```json
{
  "keys": {
    "Capture": "f13"
  },
  "modes": [
    {
      "name": "ABXY fast",
      "buttons": ["A", "B", "X", "Y"],
      "start": {"gesture": "double-tap-hold", "withinMs": 300},
      "type": "sustain",
      "timeoutMs": 375,
      "keys": {"start": "f15", "end": "f16"}
    }
  ]
}
```

Key names: `keypad-*`, `keypad-/`, `keypad--`, `keypad-+`, `keypad-.`, `keypad-=`, `keypad-enter`, `keypad-clear`, `f13` to `f20`.

JoyUnlock reads the config when it starts; restart it after a change:

```bash
launchctl kickstart -k gui/$(id -u)/local.accessibility.joyunlock
```

The log says how many modes it loaded, or why it ignored the config.

## Install

Needs the Xcode command line tools (`swiftc`).

```bash
./install.sh
```

This builds JoyUnlock into `~/Library/Application Support/JoyUnlock/`, signs it ad hoc, and runs it at login as the LaunchAgent `local.accessibility.joyunlock`. The log is `~/Library/Logs/JoyUnlock.log`.

Then, in **System Settings → Privacy & Security**, allow **JoyUnlock** under:

- **Input Monitoring**, to read the Joy-Con
- **Accessibility**, to send keys

Run `./install.sh` again to restart it. Check the log: "not trusted for Accessibility" means keys are not sent.

macOS ties both permissions to the exact build. After changing `main.swift` and reinstalling, **remove** JoyUnlock from both lists (−) and **add it again** (+, then ⌘⇧G and `~/Library/Application Support/JoyUnlock/JoyUnlock`); switching the old entry off and on is not enough. Running `install.sh` with no changes keeps the build and the permissions.

To remove it:

```bash
./install.sh uninstall
```

## How it works

A Joy-Con connected over Bluetooth sends input report `0x3F` (simple HID mode) or `0x30` (full mode) when a button changes; JoyUnlock reads both.

- `0x3F`: byte 1 on the right Joy-Con: A (bit 0), X (1), B (2), Y (3). Byte 2: left stick press (2), right stick press (3), Home (4), Capture (5), L or R (6), ZL or ZR (7).
- `0x30`: byte 3: Y (0), X (1), B (2), A (3), R (6), ZR (7). Byte 4: right stick press (2), left stick press (3), Home (4), Capture (5). Byte 5: L (6), ZL (7).

The bits were checked on a pair of Joy-Cons, alone and together, in December 2026; Capture and Home in `0x30` only.

When a Joy-Con connects or disconnects, JoyUnlock lets go of any key it holds; when it stops, it also ends any mode that is on.
