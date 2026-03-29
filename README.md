# Pluggo

Pluggo is a macOS menu bar app that hosts **Audio Unit (AU) guitar plugins**.

Built with **Swift 6**, **SwiftUI**, **AVAudioEngine**, and **CoreAudio**. Target: **macOS 14+**.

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