# DockIR

**Switch your TV to the right input automatically when you dock a Windows handheld.**

DockIR uses a $15 ESP32 IR blaster that plugs into a USB port on your dock. When you dock a
Windows handheld (Legion Go, ROG Ally, Steam Deck running Windows, and others), Windows sees the
blaster appear. A small background agent then tells it to send your TV's "HDMI 3" (or any other)
IR code.

![How DockIR works: the handheld docks, the IR blaster on the dock's USB port sends the code, and the TV switches to HDMI 3](docs/how-it-works.svg)

![The DockIR setup window](docs/app.png)

- Setup is a point-and-click PowerShell GUI, so there is nothing to compile by hand.
- IR codes are **downloaded on demand** from [Flipper-IRDB](https://github.com/Lucaslhm/Flipper-IRDB):
  122+ TV brands, plus projectors, soundbars, receivers and more.
- You can send several codes in order, for example power on, wait, then HDMI 2.
- You choose what the blaster's own button sends on a **press** and on a **hold**: one code or several in a row. The codes are stored on the blaster.
- A **Remote** tab sends Power on/off, Power toggle, Source and HDMI 1-3 on demand, for troubleshooting.
- No admin rights, no cloud, no Home Assistant. The agent is a per-user logon task.

## Hardware

![M5Stack AtomS3 Lite: IR LED on G4, button on G41, RGB LED on G35, USB-C, Grove port on G1/G2, and reset button](docs/atoms3-lite.svg)

| Part | Notes |
|---|---|
| **M5Stack AtomS3 Lite** (~$15) | ESP32-S3 with a built-in IR LED, button and RGB LED. Recommended. |
| USB-C cable | Plug the blaster into a USB port **on the dock**, not on the handheld. |
| *Optional:* IR emitter cable (3.5 mm "IR extender") | The built-in LED only reaches about 1-2 m (3-6 ft). Stick an emitter on the TV's IR window and wire it to the Grove port (G2 through a 100 Ω resistor, and GND). Then set **IR pin** to 2. |

Other ESP32 boards work too: the GUI has profiles for the M5Stack Atom Lite, a generic ESP32-S3 and a generic ESP32 DevKit. For a DIY board, wire an IR LED through a transistor to GPIO 4.

## Quick start

1. Download this repository (**Code → Download ZIP**) and unzip it.
2. Plug the AtomS3 Lite into the PC.
3. Double-click **`DockIR.cmd`**. The first time it opens, it puts a **DockIR** shortcut on your desktop, so you can use that from then on.
   Keep the unzipped folder, because the shortcut points to it. To add the shortcut again later, use **More... -> Put a DockIR shortcut on the desktop**.
4. **Blaster** tab: check that the right port is selected at the top, then click **Install / update firmware**.
   The first time, this installs Arduino CLI and ESP32 support, which takes a few minutes. The top bar should then read *Connected - DockIR firmware*.
5. **Setup** tab: pick your brand and click **Load codes**. Select a code and click **Test** (or double-click it) until your TV reacts.
6. Under **Add selected to**, click **When docked**, **Button press** or **Button hold** to add the code to that list.
   Use **Up** / **Down** to change the order, and set **Wait after docking** and **Gap between codes**.
7. Click **Save and apply**.
8. Undock, switch the TV to another input, and dock again.

The window has three tabs:

| Tab | What it's for |
|---|---|
| **Setup** | Find and test your TV's codes, and set what's sent when you dock and when you press or hold the blaster's button (**Physical Button Setup**) |
| **Remote** | Large buttons that send Power on/off, Power toggle, Source and HDMI 1-3 right away. They fill in automatically from the brand you load, or use **Remote...** on the Setup tab. |
| **Blaster** | Firmware install, IR LED pin and LED test |

To open straight on a tab, for example from a desktop shortcut: `DockIR.ps1 -Tab Remote` (the options are `Setup`, `Remote` and `Blaster`).

### What "Save and apply" does

Nothing is installed until you click **Save and apply**. Then DockIR:

1. Writes your settings to `%LOCALAPPDATA%\DockIR\config.json`.
2. If **Send codes when docked** is ticked and the When docked list isn't empty, copies `DockIR-Agent.ps1` to `%LOCALAPPDATA%\DockIR`
   and registers a per-user **scheduled task** named `DockIR` that starts it at logon (and starts it now). No admin rights are needed.
   If the box is unticked, the task is removed.
3. Writes the button press and hold codes to the blaster's own memory over USB, so the button also works with no PC attached.

**Remote** buttons are saved as soon as you assign them.

### Button press and hold

If **On hold** is empty, a press sends the **On press** codes right away. If **On hold** has codes, a short press sends **On press** when you
let go, and holding for 1 second sends **On hold**. Hold needs firmware 1.1 or later; the top bar tells you if yours needs an update.

### Turning the TV on, without turning it off

A normal power button is a toggle: if the TV is already on, it turns it off. DockIR has built-in **Power on** codes that only turn the TV on.
They're in the code list when you load one of these brands, and they fill in the **Power on** button on the Remote tab:

| Brand | Code | Status |
|---|---|---|
| Samsung | Samsung32 `07` / `99` | Tested on a TV |
| Sony | SIRC `01` / `2E` | Found on real Sony remotes in the database; not tested with DockIR |
| LG | NEC `04` / `C4` | Listed in LG manuals as "Only Power On"; not tested with DockIR |
| Vizio | NEC `04` / `2A` | From a single source for one older model; not tested |
| TCL (Roku models) | NECext `EA C7` / `68 97` | From a single source; not tested. Some owners report it doesn't work when the TV is fully off |

TCL's Google TV and Android models don't seem to have one. Their **Home** button is reported to wake the TV without turning it off, so try that instead.

To test yours, turn the TV off, wait 15 seconds, and click **Power on** on the Remote tab. Then click it again: the TV should stay on.
To use it when docking, put it first in **When docked** and set **Gap between codes** to about 8000 ms, so the TV has time to start before the HDMI code.
If you try one that isn't marked as tested, please open an issue and say how it went.

### My TV brand has no "HDMI 3" code

Most remotes only have an **Input/Source** button that cycles through the inputs, and the database
records what remotes send. Some brands do have hidden "discrete" codes that jump straight to an input. You have three options:

- Set **Show** to *Inputs and power* and try the codes listed there. Discrete input codes are sometimes named oddly.
- Build a sequence from the Source button plus arrow and OK codes, all of which are in the list under *Everything*.
- Find your TV's discrete code online (for example on remotecentral.com) and add it with **More... → Enter a code by hand**.
  You can also load any Flipper `.ir` file with **More... → Open a Flipper .ir file**.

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
| `PING` | `DOCKIR 1.1` | identify |
| `SEND <freq> <mark> <space> ...` | `OK` | send once (timings in µs) |
| `SAVE` / `SAVEHOLD <freq> <mark> <space> ...` | `OK` | store the button press / hold code |
| `FIRE` / `FIREHOLD` | `OK` / `NOCODE` | send the stored press / hold code |
| `CLEAR` / `CLEARHOLD` | `OK` | forget the stored press / hold code |
| `PIN <gpio>` / `INFO` / `LEDTEST` | | IR pin, status (`PIN 4 SAVED 135 HOLD 0`), 3 s LED test |

## Troubleshooting

- **The TV doesn't react to any code:** click **LED test** on the Blaster tab and look at the blaster's LED through a phone camera.
  Use the front camera, because many rear cameras filter out IR. If it lights up, move the blaster closer or use an emitter cable.
- **It works from the GUI but not on dock:** raise **Wait after docking**. Some TVs ignore commands for a few
  seconds after a new HDMI signal appears or after turning on. Check `%LOCALAPPDATA%\DockIR\agent.log`.
- **The button only works while docked:** many docks only power their USB ports while a host is connected.
- **"GitHub rate limit reached":** GitHub allows 60 lookups per hour without signing in. Brands you've already downloaded keep working offline.
- **Firmware upload fails:** hold the AtomS3's button while plugging it in to enter download mode, then retry.

## Uninstall

Untick **Send codes when docked** and click **Save and apply**. This removes the scheduled task. Then delete `%LOCALAPPDATA%\DockIR` and the desktop shortcut.

## Files

| File | |
|---|---|
| `DockIR.cmd` | double-click launcher |
| `DockIR.ps1` | setup GUI (`-Tab Remote` opens on a tab, `-FlashFirmware -Port COMx` flashes from the console) |
| `DockIR.ico` | window icon (made by `tools/New-DockIRIcon.ps1`) |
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
