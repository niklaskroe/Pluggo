# Pluggo

Pluggo is a macOS menu bar app that hosts **Audio Unit (AU) guitar plugins**.

Built with **Swift 6**, **SwiftUI**, **AVAudioEngine**, and **CoreAudio**. Target: **macOS 14+**.

<img width="1405" height="1003" alt="Bildschirmfoto 2026-03-29 um 21 30 10" src="https://github.com/user-attachments/assets/b69b0a54-f41e-497d-8c45-33f14f0a8297" />

## Features

- Hosts installed AU effects in a simple plugin chain
- Shows native plugin editors (with a generic fallback)
- Designed for live, low-latency audio processing

## Build

This project uses **XcodeGen**.

```bash
xcodegen generate
xcodebuild -project Pluggo.xcodeproj -scheme Pluggo -configuration Debug build
```

## Notes

- `Pluggo.xcodeproj` is generated — don’t edit it manually.
- Microphone permission is required for input monitoring.
- If audio goes silent after rebuilds, you can reset mic permission:

```bash
tccutil reset Microphone dev.pluggo.app
```
