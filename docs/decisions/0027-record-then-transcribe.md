# 0027 Record, then transcribe

Status: accepted, 2026-12-23.

## Context

Dictation showed a live transcript. It was distracting, because the reader stopped to fix
things that cleanup was about to fix, and it was where the bugs were. Streaming also shaped
everything around it: a session state machine, WebSocket transports, a transcript
assembler, rolling cleanup, a pill that measured text, and a trace to explain what had
happened.

Measured before deciding: xAI's file endpoint transcribes 24 seconds of speech in 1.2 s and
20 minutes in 12 s, and cleanup adds about as long again. The live text bought very little time.

## Decision

- **A dictation is a file.** `Recorder` writes one with `AVCaptureAudioFileOutput`. Pressing
  the hotkey again transcribes it, cleans it and pastes it. If transcription fails, the
  file is kept so it can be tried again, with another provider if need be. The limit is 20
  minutes, and a recording that reaches it is transcribed like any other.
- **One controller, one value.** `Controller.activity` says what the app is doing: idle,
  recording, transcribing, reading or showing a notice. One task runs behind it, and
  replacing the task cancels it. The overlay, menu and hotkeys follow that value and keep no
  state of their own.
- **The system's hotkey service.** `RegisterEventHotKey` replaces the event tap. It sees only
  the keys that are registered, and Escape and Space are registered only while they do
  something. The keys are fixed at ⌥D and ⌥S.
- **Cleanup works on sections.** Given a long transcript whole, the model drops parts of it.
  It gets whole sentences in sections of 80 words or more, several at once where the
  provider allows. Each result has to keep the speaker's words. A section that fails that check,
  or takes longer than eight seconds, is used as it was transcribed.
- **One object per Local feature.** `LocalModels` owns the download, loading, unloading and
  removal of a feature's models. Parakeet now runs its offline encoder, which was more
  accurate than the streaming one, and needs no separate speech detector.
- **The overlay is a fixed clear window** in which SwiftUI animates either a shape that grows
  out of the notch or a glass capsule. It is never resized and never takes the focus, or the
  paste would have nowhere to go.
- **Settings are an AppKit window** with a standard toolbar of tabs. SwiftUI's `Settings`
  scene forbids its window from joining a full-screen space, so it could not open over a
  full-screen app. This also means the app never needs a Dock icon.

Removed with no replacement: the "reply with EchoType" phrase that pressed Return, the
microphone test, alternative hotkeys, the language picker, the cleanup inspector and the
model file table. The MCP `speak` tool stays.

## Speed

Measured on 2026-12-23 with xAI, the wait after stopping is about 1.0 s for 5 seconds of
speech, 1.7 s for 24 and 3.4 s for 110. Recording, finding the field and pasting are under
0.1 s of it. The rest is xAI, split about evenly between transcription and cleanup.

The connection to xAI is opened when recording starts, which takes about 60 ms off the wait.
Cleanup uses `grok-4.20-0309-non-reasoning`, which answers about 0.1 s sooner than `grok-4.3`
on average and is steadier. On the same recordings it kept a sentence that `grok-4.3` deleted,
and its one fault was turning "And additionally" into "Additionally". The transcript is sent
inside tags, so that the model does not answer a dictated question.

These were tried and left out, because each one changed or lost spoken words:

- **The streaming endpoint** finishes about 0.2 s after stopping whatever the length, but
  misheard names and broke sentences at pauses.
- **Overlapping parts sent side by side** halve the transcription of a two-minute recording
  and take a 20-minute one from 17 s to 2.5 s. Each part has less context, so names that are
  not keyterms come out wrong more often.
- **Letting cleanup answer "unchanged"** saves up to 0.3 s, but it then missed small fixes.

Priority processing and WAV files were no faster.

## What this replaces

- Entirely: [0002](0002-speech-signal-from-observed-protocol.md) to
  [0009](0009-overlay-behaviour.md), [0011](0011-settings-window-activation.md),
  [0013](0013-test-button-and-system-rows.md), [0015](0015-settings-window-layout.md),
  [0017](0017-batch-pass-on-commit.md), [0021](0021-revise-committed-dictation.md),
  [0023](0023-last-dictation-window.md) and
  [0024](0024-dictation-operation-lifetime.md).
- In part:
  - [0010](0010-settings-storage-and-api-key.md): settings are still one JSON value whose
    fields decode separately, and keys are still Keychain items named after their provider.
    The hotkey, language and reply fields are gone.
  - [0012](0012-capture-with-avcapturesession.md): still `AVCaptureSession`, for the same
    Bluetooth reason, but it writes a file.
  - [0019](0019-native-macos-app-and-core-boundary.md): the core and app split stands.
    The session it describes is gone.
  - [0020](0020-pasteboard-insertion-and-selection-copy.md): unchanged, except that a lost
    destination offers a Copy button, and a space goes before the text when it would run into
    the word ahead of the caret.
  - [0022](0022-voice-replies.md): the MCP server stands. Sending replies is gone.
  - [0025](0025-provider-adapters.md): each provider still sits behind its own folder, with a
    smaller contract in `Provider.swift`.
  - [0026](0026-local-model-stack.md): the models stand. The streaming encoder, speech
    detector, setup queue and file inventory are gone.

## Known gaps

- Bluetooth microphones, and one disconnecting part way through, have not been tried.
- xAI may word some failures in ways that `HTTPStatus` does not recognise. They show as a
  general error with the status code.
