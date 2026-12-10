# DockIR

**Switch your TV to the right input automatically when you dock a Windows handheld.**

DockIR uses a $15 ESP32 IR blaster that plugs into a USB port on your dock. When you dock a
Windows handheld (Legion Go, ROG Ally, Steam Deck running Windows, and others), Windows sees the
blaster appear. A small background agent then tells it to send your TV's "HDMI 3" (or any other)
IR code.

- Setup is a point-and-click PowerShell GUI, so there is nothing to compile by hand.
- IR codes are **downloaded on demand** from [Flipper-IRDB](https://github.com/Lucaslhm/Flipper-IRDB):
  122+ TV brands, plus projectors, soundbars, receivers and more.
- You can send several codes in order, for example power on, wait, then HDMI 2.
- The blaster's own button sends the code too, as a manual backup.
- No admin rights, no cloud, no Home Assistant. The agent is a per-user logon task.

## Hardware

| Part | Notes |
|---|---|
| **M5Stack AtomS3 Lite** (~$15) | ESP32-S3 with a built-in IR LED, button and RGB LED. Recommended. |
| USB-C cable | Plug the blaster into a USB port **on the dock**, not on the handheld. |
| *Optional:* IR emitter cable (3.5 mm "IR extender") | The built-in LED only reaches about 1-2 m (3-6 ft). Stick an emitter on the TV's IR window and wire it to the Grove port (G2 through a 100 Ω resistor, and GND). Then set **IR pin** to 2. |

Other ESP32 boards work too: the GUI has profiles for the M5Stack Atom Lite, a generic ESP32-S3 and a generic ESP32 DevKit. For a DIY board, wire an IR LED through a transistor to GPIO 4.

## Quick start

1. Download this repository (**Code → Download ZIP**) and unzip it.
2. Plug the AtomS3 Lite into the PC.
3. Double-click **`DockIR.cmd`**.
4. **1. IR blaster:** pick the COM port, then click **Install firmware...**.
   The first time, this installs Arduino CLI and ESP32 support, which takes a few minutes. The status should then read *Ready: DockIR firmware*.
5. **2. Find your TV's codes:** pick your brand and click **Download codes**. Select a code and click
   **Test selected** (or double-click it) until your TV switches. Then click **Add to dock sequence**.
6. **3. When the handheld is docked:** add more steps if you need them, then click **Save and enable on dock**.
7. Undock, switch the TV to another input, and dock again.

### My TV brand has no "HDMI 3" code

Most remotes only have an **Input/Source** button that cycles through the inputs, and the database
records what remotes send. Some brands do have hidden "discrete" codes that jump straight to an input. You have three options:

- Set **Show** to *Inputs and power* and try the codes listed there. Discrete input codes are sometimes named oddly.
- Build a sequence from the Source button plus arrow and OK codes, all of which are in the list under *Everything*.
- Find your TV's discrete code online (for example on remotecentral.com) and add it with **Enter code...**.
  You can also load any Flipper `.ir` file with **Open .ir file...**.

## How it works

```
DockIR.ps1 (GUI) ──downloads──> Flipper-IRDB .ir files (cached in %LOCALAPPDATA%\DockIR\cache)
      │  encodes protocol + address/command into raw IR timings
      ├──saves──> %LOCALAPPDATA%\DockIR\config.json
      └──registers──> scheduled task "DockIR" (at logon) ──runs──> DockIR-Agent.ps1

DockIR-Agent.ps1: blaster's COM port appears (= docked) → wait N s → "SEND <freq> <timings>" over USB serial
Firmware (ESP32): plays the timings on a 36-40 kHz carrier using hardware PWM
```

All protocol work happens on the PC side, so the firmware never needs updating for a new TV.
Supported protocols: NEC, NECext, NEC42, NEC42ext, Samsung32, SIRC (12/15/20), RC5, RC5X, RC6,
Kaseikyo (Panasonic), RCA, Pioneer, and raw captures.

### Firmware serial commands (115200 baud)

| Command | Reply | |
|---|---|---|
| `PING` | `DOCKIR 1.0` | identify |
| `SEND <freq> <mark> <space> ...` | `OK` | send once (timings in µs) |
| `SAVE <freq> <mark> <space> ...` | `OK` | store for the button and `FIRE` |
| `FIRE` | `OK` / `NOCODE` | send the stored code |
| `PIN <gpio>` / `INFO` / `LEDTEST` / `CLEAR` | | IR pin, status, 3 s LED test, forget stored code |

## Troubleshooting

- **The TV doesn't react to any code:** click **LED test** and look at the blaster's LED through a phone camera.
  Use the front camera, because many rear cameras filter out IR. If it lights up, move the blaster closer or use an emitter cable.
- **It works from the GUI but not on dock:** raise **Wait after docking**. Some TVs ignore commands for a few
  seconds after a new HDMI signal appears or after turning on. Check `%LOCALAPPDATA%\DockIR\agent.log`.
- **The button only works while docked:** many docks only power their USB ports while a host is connected.
- **"GitHub rate limit reached":** GitHub allows 60 lookups per hour without signing in. Brands you've already downloaded keep working offline.
- **Firmware upload fails:** hold the AtomS3's button while plugging it in to enter download mode, then retry.

## Uninstall

Click **Disable / uninstall** in the GUI. This removes the scheduled task. Then delete `%LOCALAPPDATA%\DockIR`.

## Files

| File | |
|---|---|
| `DockIR.cmd` | double-click launcher |
| `DockIR.ps1` | setup GUI (`-FlashFirmware -Port COMx` flashes from the console) |
| `DockIR.Core.ps1` | device I/O, code download, `.ir` parsing, protocol encoders, task install |
| `DockIR-Agent.ps1` | background dock watcher (copied to `%LOCALAPPDATA%\DockIR`) |
| `firmware/DockIR/DockIR.ino` | ESP32 firmware (Arduino) |

## Credits

IR codes come from [Flipper-IRDB](https://github.com/Lucaslhm/Flipper-IRDB) and its contributors.
They are downloaded at runtime, not bundled with this project. The protocol timings follow the
[Flipper Zero firmware](https://github.com/flipperdevices/flipperzero-firmware) definitions, so the
database's codes are reproduced exactly.

## License

MIT, see [LICENSE](LICENSE).
