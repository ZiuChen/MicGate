# MicGate

<img src="Resources/AppIcon-1024.png" width="128" alt="MicGate app icon" align="right">

**English** · [简体中文](README.zh-CN.md)

MicGate is a small macOS menu-bar microphone gate. It routes a physical microphone to **BlackHole 2ch** and keeps the signal muted until you turn voice on — from the menu or with the **Home** button on a Beitong Kunpeng 20 controller (2.4 GHz XInput, Bluetooth XInput, or NS/Switch mode).

It was written for streaming a macOS game with Douyin Live Companion, where the streaming app expects one continuously available microphone input, but it is not tied to Douyin.

```text
physical microphone ──(only while voice is on)──▶ MicGate ──▶ BlackHole 2ch ──▶ streaming app's microphone input
```

## Features

- Lives only in the macOS menu bar; no Dock icon.
- Starts **muted**. A normal microphone icon means voice is open; a slashed microphone icon means muted. Both are native template-rendered glyphs with no color coding.
- Toggles with a single **Home** press on the controller, or from the menu.
- While voice is open, a compact frosted-glass HUD appears near the top center of the screen (microphone glyph + “麦克风已开启”). It fades in and out and is designed not to take focus or leave a full-screen game. It is a non-activating panel that ignores mouse input and joins all Spaces / full-screen auxiliary windows.
- The microphone capture IOProc is started only when voice is turned on and stopped immediately when it is turned off. No audio is captured while muted.
- Selects a different microphone from the menu. The choice is remembered by device UID.
- Writes 48 kHz stereo Float32 PCM to BlackHole 2ch; a 20 ms gain ramp avoids clicks.
- Mutes on system sleep, screen lock, or controller disconnect. The app also starts muted after launch, wake, and reconnect.
- Uses only local CoreAudio and IOHID APIs. No network access, no analytics, no recording.

## Requirements

- macOS 14 or newer. Built and tested on macOS 27.2.1 on Apple silicon.
- [BlackHole 2ch](https://github.com/ExistentialAudio/BlackHole) installed and working.
- A microphone and BlackHole 2ch that both run at **48 kHz**. The tested microphone is the 1-channel 48 kHz built-in/external mic.
- Xcode or the Swift command-line tools to build.
- Optional controller trigger: **Beitong BTP-KP20** in any of the three tested modes — **2.4 GHz receiver / XInput** (USB VID `0x20BC`, PID `0x5128`), **Bluetooth XInput** (enumerates as `Xbox Wireless Controller`, VID `0x045E`, PID `0x02E0`) or **NS / Switch** (VID `0x057E`, PID `0x2009`). Without the controller, the menu item still works.

## Build and run

```bash
git clone https://github.com/ZiuChen/MicGate.git
cd MicGate
./Scripts/build-app.sh
open build/MicGate.app
```

The build script creates `build/MicGate.app`, copies the app icon, and ad-hoc signs the bundle. You can move it to `/Applications` if you like. There are no third-party runtime dependencies.

Run the tests with:

```bash
swift test --disable-sandbox
```

The icon is generated from code and committed as `Resources/AppIcon.icns`. Regenerating it (optional) needs Python with Pillow and numpy:

```bash
python3 Scripts/make-icon.py
```

## First run

1. Make sure **BlackHole 2ch** is installed. Do not make BlackHole the system input or system output device.
2. Start MicGate and allow the **Microphone** permission prompt.
3. If the Home button does nothing, open the MicGate menu → **打开系统设置 → 输入监控权限…** and allow input monitoring for MicGate.
4. In your streaming app, choose **BlackHole 2ch** as the microphone input. Leave the system output on your speakers or headphones.
5. Press **Home** on the controller, or choose the menu action. The menu-bar icon switches from slashed to plain when voice is open; press again to close it.

> **Important:** BlackHole is full-duplex. If your macOS default output is a Multi-Output Device that includes BlackHole, game and system audio also enter BlackHole and will be picked up by the microphone input. Keep BlackHole dedicated to MicGate — set the system output to your speakers or headphones.
>
> Your streaming app must explicitly select BlackHole 2ch as its microphone source. MicGate does not change your system default input or output device.

## Using it with a controller

Three modes of the tested Beitong BTP-KP20 are supported:

- **2.4 GHz receiver / XInput**: macOS names the device `BTP-KP20 BFM` (VID `0x20BC`, PID `0x5128`). Its 11-byte report `0x03` has a 16-bit button field in bytes 3–4 (Buttons 1–15 plus the Consumer 0x69 bit at bit 15). The **Home** mask is `0x001000` (byte 4 bit 4).
- **Bluetooth XInput**: enumerates as `Xbox Wireless Controller` (VID `0x045E`, PID `0x02E0`). Its 16-byte report `0x01` has a 10-bit button field in bytes 14–15; **Home / Guide** is the separate report `0x02` (System Main Menu), with value `0x01` while held and `0x00` when released.
- **NS / Switch mode**: `BTP-KP20 NS` (VID `0x057E`, PID `0x2009`). Its 64-byte report `0x30` has a 24-bit button mask in bytes 3–5. The **Home** mask is `0x001000`.

MicGate parses the raw report itself in all three modes. It intentionally does not use macOS's decoded button values: in NS mode this controller's HID descriptor starts the button fields at byte 1, so the system-side `IOHIDValue` button view reports the timer byte as buttons and is not usable.

Only a rising edge where **Home is the sole pressed button** toggles voice. A repeated report, holding Home down, Home pressed together with another button, or a second press within 250 ms is ignored. **M1** and **M2** are ordinary buttons that remain available to the game and are not bound by MicGate. **TURBO** does not appear in the HID input report at all — it is handled inside the controller firmware as a turbo modifier / lighting key and cannot be used as a normal app trigger.

The mapping was verified on this firmware and these three modes. Another controller mode, firmware update, or a different controller model may report different values. Without a working controller mapping, the menu toggle remains available.

## Technical notes

- On macOS 26/27, `AVAudioEngine.inputNode.audioUnit` and `AVAudioEngine.outputNode.audioUnit` are the same unified IO AudioUnit. Setting the input and output to different devices fails with `-10851`. MicGate therefore uses two independent CoreAudio `AudioDeviceIOProc`s: one for the microphone and one for BlackHole 2ch.
- The microphone `AudioDevice` IOProc is not started until voice is turned on. The BlackHole output IOProc runs continuously and writes zeros while muted.
- A 100 ms protected stereo ring buffer bridges the two clocks. Excess input is dropped oldest-first so latency cannot grow. Output gain ramps linearly over 20 ms (at 48 kHz) on both transitions.
- Both selected devices are validated before start: 48 kHz nominal rate, packed Float32 interleaved PCM, two output channels for BlackHole 2ch.
- HID uses `IOHIDManager` and a raw input-report callback; it is scheduled on the main run loop. It matches all three tested devices: `0x057E:0x2009` (NS / Switch), `0x20BC:0x5128` (2.4 GHz receiver / XInput) and `0x045E:0x02E0` (Bluetooth XInput).
- The HUD is a borderless `.nonactivatingPanel` at `.statusBar` window level. It ignores mouse events, never becomes key or main, uses `.canJoinAllSpaces` + `.fullScreenAuxiliary`, and is shown with `orderFrontRegardless()` only — MicGate never calls `NSApp.activate` for it. Its alpha animates over 0.20 s in and 0.24 s out.
- The HUD's window shadow is disabled in favor of a rounded `CALayer.shadowPath` on the root view; the `NSVisualEffectView` also has a matching rounded alpha mask. This keeps the glass and its shadow rounded even on a white desktop, avoiding a rectangular fringe.
- Both menu-bar images are built on an 18×18 pt canvas from the same `mic.fill` base glyph. The muted state adds a slash to that identical base, so the microphone body stays aligned when toggling. They remain monochrome template images; no color tint is applied.
- Only the selected input device UID is persisted in `UserDefaults`. State changes are appended to `~/Library/Logs/MicGate/MicGate.log`; the menu has a Finder reveal item. Logs contain timestamps, device names, and gate/controller state events, never audio samples.

## Known limitations

- Only the tested 48 kHz microphone input path is supported. Devices at another nominal rate are rejected with a message instead of being resampled.
- Home-button support is limited to the three tested BTP-KP20 report formats (2.4 GHz XInput, Bluetooth XInput and NS / Switch). The menu toggle is the fallback.
- The local build is ad-hoc signed and not notarized. Since you build it locally, it normally runs without a Gatekeeper alert.
- This is an unofficial utility, not affiliated with Beitong, Douyin, or Existential Audio.

## License

[MIT](LICENSE)
