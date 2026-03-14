# Swift 6 Concurrency on the Real-Time Audio Thread

## Problem

After granting microphone permission the app crashed with:

```
_dispatch_assert_queue_fail
```

The crash occurred inside `swift_task_isCurrentExecutorWithFlagsImpl` — a Swift 6 runtime check that fires whenever the runtime verifies actor isolation. It is incompatible with CoreAudio's real-time render thread, which is not a dispatch queue and cannot satisfy any queue assertion.

### What was tried and failed

| Approach | Why it crashed |
|---|---|
| `Task { @MainActor in self.level = v }` inside tap | Schedules a Swift task from the render thread; runtime checks actor isolation on the audio thread immediately |
| `DispatchQueue.main.async { self.level = v }` with `AudioEngine` marked `@MainActor` | Swift 6 still emits an executor check at the capture site because `self` is actor-isolated |
| `CFRunLoopPerformBlock` + `MainActor.assumeIsolated` | `assumeIsolated` performs the same executor assertion — crash |

The root cause: any Swift 6 actor isolation check (`@MainActor`, `assumeIsolated`, `Task { @MainActor }`) executes `swift_task_isCurrentExecutorWithFlagsImpl` which calls `dispatch_assert_queue`. CoreAudio's render thread is **not** a dispatch queue, so this always aborts.

## Fix

Remove `@MainActor` from `AudioEngine` entirely and from the level `@Published` properties. The tap callbacks can then write `inputLevel` / `outputLevel` directly without any actor hop — no isolation check is emitted.

```swift
// AudioEngine.swift
final class AudioEngine: ObservableObject {          // NOT @MainActor
    @MainActor @Published private(set) var isRunning = false   // only mutated from @MainActor methods
    @MainActor @Published private(set) var lastError: AudioEngineError?
    @Published private(set) var inputLevel: Float = 0          // written from audio thread, no isolation
    @Published private(set) var outputLevel: Float = 0

    private func startMetering() {
        inputMixer.installTap(onBus: 0, bufferSize: 1024, format: fmt) { [weak self] buffer, _ in
            self?.inputLevel = buffer.rmsLevel(channel: 0)     // safe: no actor hop
        }
    }
}
```

`objectWillChange` will fire on the audio thread for level updates. This is fine as long as no subscriber does UI work directly on `AudioEngine`. All UI consumers go through `AppState`, which hops to the main thread via Combine:

```swift
// AppState.swift
engine.$inputLevel
    .receive(on: RunLoop.main)   // hop to main before SwiftUI sees it
    .assign(to: &$inputLevel)
```

## Rule of thumb

> Never use Swift actors, `Task`, `await`, or `assumeIsolated` inside an `AVAudioEngine` tap or any CoreAudio render callback. Use plain data writes (guarded by `nonisolated(unsafe)` or non-isolated `@Published`) and hop to the main thread downstream via Combine or a serial `DispatchQueue`.
