# MicGate

<img src="Resources/AppIcon-1024.png" width="128" alt="MicGate 应用图标" align="right">

[English](README.md) · **简体中文**

MicGate 是一个轻量的 macOS 菜单栏麦克风开关。它把物理麦克风接到 **BlackHole 2ch**，平时保持静音，只有你打开语音时才把声音送出去。可以用菜单切换，也可以用北通鲲鹏 20 手柄在 2.4G XInput、蓝牙 XInput 或 NS / Switch 模式下的 **Home** 键切换。

它面向用抖音直播伴侣推流 macOS 游戏的场景：直播软件始终能看到一个可用的麦克风输入，但 MicGate 在中间控制是否真的采集并送出声音。它本身不依赖抖音。

```text
物理麦克风 ──(仅语音开启时)──▶ MicGate ──▶ BlackHole 2ch ──▶ 直播软件的麦克风输入
```

## 功能

- 只驻留在 macOS 菜单栏，不显示 Dock 图标。
- 启动时默认**静音**。普通麦克风图标表示已开麦，带斜杠的麦克风图标表示静音。两个都是系统模板图标，不使用颜色区分状态。
- 可用手柄 **Home** 键单击切换，也可用菜单切换。
- 开麦时在屏幕中心偏上的位置显示一块小型毛玻璃 HUD（麦克风图标 + “麦克风已开启”），关闭后渐隐。它不抢焦点、不改变全屏游戏的 Space：窗口是非激活面板，忽略鼠标事件，并加入所有 Space 与全屏辅助层。
- 只有开麦时才启动麦克风采集 IOProc；关闭后立即停止，静音期间不采集麦克风。
- 菜单里可选择麦克风，选择结果按设备 UID 记住。
- 以 48 kHz、双声道 Float32 PCM 写入 BlackHole 2ch，并做 20 ms 增益渐变以避免爆音。
- 系统睡眠、锁屏或手柄断开时自动静音；启动、唤醒、重连后也保持静音。
- 仅使用本地 CoreAudio 和 IOHID API。不联网、不统计、不录音。

## 环境要求

- macOS 14 及以上。已在 Apple 芯片的 macOS 27.2.1 上构建并测试。
- 已安装并可使用 [BlackHole 2ch](https://github.com/ExistentialAudio/BlackHole)。
- 麦克风和 BlackHole 2ch 都使用 **48 kHz**。已测试的是 1 声道、48 kHz 的宿主/外置麦克风。
- 需要 Xcode 或 Swift 命令行工具来构建。
- 可选手柄触发：**北通 BTP-KP20** 的三种已验证模式 —— **2.4G 接收器 / XInput**（USB VID `0x20BC`，PID `0x5128`）、**蓝牙 XInput**（枚举为 `Xbox Wireless Controller`，VID `0x045E`，PID `0x02E0`）或 **NS / Switch**（USB VID `0x057E`，PID `0x2009`）。没有手柄时，菜单里的切换仍然可用。

## 构建与运行

```bash
git clone https://github.com/ZiuChen/MicGate.git
cd MicGate
./Scripts/build-app.sh
open build/MicGate.app
```

脚本会生成 `build/MicGate.app`、复制应用图标，并对应用做 ad-hoc 签名。可以自行拖到 `/Applications`。没有第三方运行时依赖。

运行测试：

```bash
swift test --disable-sandbox
```

图标由代码生成，`Resources/AppIcon.icns` 已提交。可选地重新生成图标需要 Python 的 Pillow 和 numpy：

```bash
python3 Scripts/make-icon.py
```

## 首次使用

1. 确认已安装 **BlackHole 2ch**。不要把 BlackHole 设成系统输入或系统输出设备。
2. 启动 MicGate，在系统弹出的提示中允许**麦克风**权限。
3. 如果按 Home 没反应，打开 MicGate 菜单 → **打开系统设置 → 输入监控权限…**，为 MicGate 打开输入监控。
4. 在你的直播软件里把麦克风输入选为 **BlackHole 2ch**。系统输出仍留给扬声器或耳机。
5. 按手柄 **Home**，或点击菜单里的切换项。开麦后菜单栏图标从带斜杠变成普通麦克风；再按一次关闭。

> **重要：** BlackHole 是全双工的。如果 macOS 的默认输出是一个包含 BlackHole 的「多输出设备」，游戏声和系统声也会进入 BlackHole，被直播软件当成麦克风声音。请让 BlackHole 只供 MicGate 使用，系统输出设为扬声器或耳机。
>
> 直播软件必须明确把麦克风输入选成 BlackHole 2ch；MicGate 不会改系统默认输入或输出设备。

## 手柄说明

已测试的北通 BTP-KP20 支持三种连接模式：

- **2.4G 接收器 / XInput 模式**：macOS 里的产品名是 `BTP-KP20 BFM`（VID `0x20BC`、PID `0x5128`）。11 字节的输入报告 `0x03` 在第 3–4 字节有一个 16 位按键字段（Button 1–15 加上 bit 15 的 Consumer 0x69 位），**Home** 掩码是 `0x001000`（第 4 字节 bit 4）。
- **蓝牙 XInput 模式**：macOS 里枚举为 `Xbox Wireless Controller`（VID `0x045E`、PID `0x02E0`）。16 字节的报告 `0x01` 在第 14–15 字节有一个 10 位按键字段；**Home / Guide** 是单独的 Report `0x02`（System Main Menu），按下时值为 `0x01`，松开为 `0x00`。
- **NS / Switch 模式**：产品名 `BTP-KP20 NS`（VID `0x057E`、PID `0x2009`）。64 字节的输入报告 `0x30` 在第 3–5 字节有一个 24 位按键掩码，**Home** 掩码同样是 `0x001000`。

三种模式都由 MicGate 直接解析原始报告。NS 模式下，这个手柄的 HID 描述符从字节 1 就开始声明按钮，系统侧的 `IOHIDValue` 会把计时字节误当成按钮，不能用于判断真实输入。

只有在 **Home 单独按下**、从松开变为按下的上升沿时才会切换语音；重复报告、按住 Home、与其他按钮同时按下，以及 250 ms 内的第二次按下都会被忽略。**M1** 和 **M2** 是普通按钮，游戏仍可正常使用，MicGate 不绑定它们。**TURBO** 完全不出现在 HID 输入报告里——它是手柄固件内部的连发修饰键和灯光键，不能作为普通 App 触发键。

以上映射只在这款固件和这三种模式下验证过。切换到其他模式、升级固件或使用其他型号时，报告值可能不同。手柄映射不可用时，仍可使用菜单切换。

## 技术细节

- macOS 26/27 上，`AVAudioEngine.inputNode.audioUnit` 和 `outputNode.audioUnit` 是同一个统一的 IO AudioUnit，把输入和输出设成不同设备会失败并返回 `-10851`。因此 MicGate 使用两个独立的 CoreAudio `AudioDeviceIOProc`：一个采麦克风，一个写 BlackHole 2ch。
- 麦克风 `AudioDevice` IOProc 在开麦之前不会启动；BlackHole 输出 IOProc 常开，在静音时写入全零。
- 两个时钟之间由一个带锁的 100 ms 立体声环形缓冲区衔接；输入过多时丢弃最旧的数据，避免延迟累积。开、关时输出增益按 20 ms（48 kHz 下）线性渐变。
- 启动前会校验设备：48 kHz 标称采样率、打包 Float32 交错 PCM，以及 BlackHole 的 2 声道输出。
- HID 使用 `IOHIDManager` 的原始输入报告回调，并调度在主 run loop；同时匹配三种已验证设备：`0x057E:0x2009`（NS / Switch）、`0x20BC:0x5128`（2.4G 接收器 / XInput）和 `0x045E:0x02E0`（蓝牙 XInput）。
- HUD 是一个无边框 `.nonactivatingPanel`，窗口层级为 `.statusBar`；忽略鼠标事件、永远不会成为 key/main 窗口，使用 `.canJoinAllSpaces` + `.fullScreenAuxiliary`，并且只用 `orderFrontRegardless()` 显示——MicGate 不会为它调用 `NSApp.activate`。透明度用 0.20 s 渐显、0.24 s 渐隐动画。
- HUD 关闭了 NSWindow 自带阴影，改为在根视图的 CALayer 上设置圆角 `shadowPath`；`NSVisualEffectView` 也使用同一圆角的 alpha 遮罩。这样在白色桌面上玻璃和阴影仍保持圆角，不会再出现方形边缘。
- 两个菜单栏图标都在 18×18 pt 画布上基于完全相同的 `mic.fill` 麦克风底图生成：静音状态只在同一底图上叠加斜杠并擦出间隙，因此切换时麦克风本体不会位移。两者仍是单色模板图，不做颜色染色。
- 只把所选输入设备的 UID 存在 `UserDefaults`。状态变化追加写入 `~/Library/Logs/MicGate/MicGate.log`，菜单里有在 Finder 中显示日志的入口。日志只包含时间、设备名、开关和手柄状态，不会写入音频内容。

## 已知限制

- 目前只支持已验证的 48 kHz 麦克风输入路径。其他标称采样率的设备会提示并拒绝，而不是重采样。
- Home 键支持仅适用于已验证的三种 BTP-KP20 报告格式（2.4G XInput、蓝牙 XInput 和 NS / Switch）。菜单切换可作为后备。
- 本地构建使用 ad-hoc 签名，未做公证。自己构建并运行时通常不会触发 Gatekeeper 提示。
- 这是非官方工具，与北通、抖音或 Existential Audio 没有关联。

## 许可证

[MIT](LICENSE)
