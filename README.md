# macOS Audio Mixer

![macOS Version](https://img.shields.io/badge/platform-macOS-blue.svg)
![License](https://img.shields.io/badge/license-MIT-green.svg)
![Swift](https://img.shields.io/badge/Swift-5.0-orange.svg)

**macOS Audio Mixer** is a high-performance audio routing and mixing utility for macOS. It allows you to combine multiple hardware and virtual audio inputs (Microphones, Loopbacks) into a single unified stream, which can then be used as a source for streaming, recording, or video conferencing applications.

## 🚀 Key Features

- **Independent Output Engines:** The Master and every Monitor run on their own audio engine, so changing one never interrupts the others.
- **Low Latency Mixing:** Inputs are captured straight from Core Audio into lock-free ring buffers (no tap / player queue). Choose 128 / 256 / 512-frame hardware buffers in Settings.
- **Independent Monitoring:** Route your mix to a Master Output while simultaneously listening through one or more Monitor Outputs.
- **Custom Gain Controls:** Per-channel volume sliders, mutes, and master/monitor gain boosts.
- **Hot-Plugging Support:** Automatically detects and updates device lists when hardware is connected or removed.
- **Persistent Settings:** Automatically saves and restores your volume levels and gain configurations. Devices are remembered by their persistent UID, so settings survive reboots and re-plugging.
- **Multiple Monitors:** Add up to 8 monitor outputs (headphones, speakers…), each with its own device, volume and mute.
- **Level Meters:** Live meters on every input and output.
- **Solo / Mute / Pan** per input, plus a **peak limiter** on outputs to prevent clipping.
- **Color & Text Tags:** Label any device (e.g. "Host", "Game") and give it a color.
- **Per-monitor source muting:** keep your own mic out of your headphones while everyone else stays audible (the "Sources" button on a monitor).
- **Fault isolation:** if a device errors or stops responding, only that device goes **Offline** (with a Retry button); the rest of the mixer keeps running.
- **Optional echo effect** per output.
- **Reset:** One button in Settings deselects all devices and resets every level.
- **Light & Dark themes:** Follows the system, or force either in Settings.

## 💻 Requirements

- macOS **26.0 (Tahoe) or later**
- Apple Silicon or Intel Mac (universal build)

## 🛠 Prerequisites

To use this app to its full potential (e.g., capturing system audio), you will need a virtual audio driver. We recommend:
- [BlackHole](https://github.com/ExistentialAudio/BlackHole) (Free, Open Source)

## 📦 Installation

1. Download the latest `macOSAudioMixer-v1.1.zip` from the [Releases](https://github.com/maualkla/macosam/releases) page.
2. Unzip the file.
3. Drag `macOSAudioMixer.app` to your `/Applications` folder.
4. Open the app and grant **Microphone Permissions** when prompted.

> **"App can't be opened because Apple cannot check it for malicious software"?**
> The released build is signed ad-hoc (not notarized). Right-click the app → **Open** → **Open**, or run
> `xattr -dr com.apple.quarantine /Applications/macOSAudioMixer.app` once in Terminal.

## 📖 Usage Guide

For a detailed walkthrough on how to set up complex routing (e.g., mixing game audio + microphone for OBS), please refer to the [App Description & User Manual](../App%20description%20document.md).

## 🔨 Development & Build

If you want to build the app from source:

1. Clone the repository:
   ```bash
   git clone https://github.com/YOUR_USERNAME/macOS_OAM.git
   cd macOS_OAM/macOSAudioMixer
   ```
2. Open `macOSAudioMixer.xcodeproj` in Xcode 15+.
3. Select the `macOSAudioMixer` scheme and your Mac as the destination.
4. Build and Run (`Cmd + R`).

### Generate Shareable Build (CLI)

Run from the `macOSAudioMixer/` folder (the one containing `macOSAudioMixer.xcodeproj`):

```bash
# 1. Universal Release build (Apple Silicon + Intel), ad-hoc signed
xcodebuild -project macOSAudioMixer.xcodeproj -scheme macOSAudioMixer -configuration Release \
  -derivedDataPath build/derived ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="-" DEVELOPMENT_TEAM="" build

# 2. Package
mkdir -p ../dist/v1.1
ditto build/derived/Build/Products/Release/macOSAudioMixer.app ../dist/v1.1/macOSAudioMixer.app
(cd ../dist/v1.1 && ditto -c -k --sequesterRsrc --keepParent macOSAudioMixer.app ../macOSAudioMixer-v1.1.zip)
```

For public distribution without the Gatekeeper warning you need an Apple Developer ID certificate: sign with
`CODE_SIGN_IDENTITY="Developer ID Application: <Your Name> (<TEAMID>)"`, then notarize with
`xcrun notarytool submit ... --wait` and `xcrun stapler staple macOSAudioMixer.app`.

> The target has the *Audio Input* hardened-runtime entitlement enabled; without it a signed build
> would silently be denied microphone access.

## 🗒 Changelog

### 1.1
- Multiple monitors (up to 8), per-monitor source muting, optional echo effect
- Level meters, solo, pan, peak limiter, color & text device tags
- Direct Core Audio capture with selectable buffer size (much lower monitor latency)
- Devices saved by UID; unplugged devices resume automatically
- Fault isolation: failing devices go Offline with Retry instead of crashing the app
- Light / dark appearance, Reset button, universal binary, macOS 26+

### 1.0
- Initial release

## 📄 License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

## 🤝 Contributing

Contributions are welcome! Please feel free to submit a Pull Request.

---
*Created by [maualkla](https://github.com/maualkla)*
