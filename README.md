<p align="center">
  <img src="Resources/Logo.png" width="128" alt="EchoType logo">
</p>

<h1 align="center">EchoType</h1>

<p align="center">
  Dictation and read aloud for macOS, using xAI or local models.
</p>

<p align="center">
  <a href="https://github.com/AidanZealley/echotype/releases/latest">Download the latest release</a>
</p>

EchoType lives in the menu bar. Press <kbd>⌥</kbd><kbd>D</kbd> in any app, talk, and
press it again. EchoType transcribes what you said, tidies it up and pastes it where your
cursor is. Select text and press <kbd>⌥</kbd><kbd>S</kbd> to hear it read aloud.

<p align="center">
  <img src="docs/images/notch.png" width="520" alt="A dictation being recorded, with a sound wave and a timer on either side of the notch">
</p>

## Download and install

EchoType requires macOS 26 or later. Local models also require an Apple silicon Mac
and several gigabytes of free space.

1. Download `EchoType-<version>.dmg` from the
   [latest release](https://github.com/AidanZealley/echotype/releases/latest).
2. Open the DMG and drag EchoType into **Applications**.
3. Launch EchoType. The app is not notarized yet. If macOS blocks it, open
   **System Settings → Privacy & Security** and choose **Open Anyway**.
4. Allow **Device Control and Data Access** when prompted. EchoType uses this
   permission to paste text and read your selection.
5. Open **Settings…** from EchoType's waveform icon in the menu bar and set up a
   provider below.

macOS asks for microphone access when you first dictate. To update, quit EchoType
and replace it in Applications with the app from the latest DMG. **Settings → General**
links to the releases.

## Choose a provider

Choose providers separately on the **Dictation** and **Read Aloud** settings pages.
You can use xAI for one and Local for the other.

### xAI

xAI uses its online API for transcription, text cleanup and speech. It requires an
internet connection and your own API key. API usage is paid through your xAI account.

Create a key in the [xAI console](https://console.x.ai), choose **xAI** on the
**Dictation** or **Read Aloud** page and paste it there. Both pages share the key, which
EchoType stores in your Mac's Keychain.

<p align="center">
  <img src="docs/images/settings-xai.png" width="450" alt="The Dictation settings page with xAI chosen and a field for its API key">
</p>

### Local

Local runs English transcription, text cleanup and speech on your Mac. It is free, needs
no API key and works offline after setup. EchoType uses Parakeet for transcription, Qwen
for cleanup and Kokoro for read aloud.

Choose **Local** on either page and click **Download**. The dictation models take about
3 GB and the voice about 90 MB. The first load can take a minute.

Downloaded models stay on your Mac when you switch providers. **Remove…** on the same page
deletes them. Do that before uninstalling, because moving the app to Trash leaves them
behind. See the [local storage guide](docs/local-models.md) for details.

<p align="center">
  <img src="docs/images/settings-local.png" width="450" alt="The Read Aloud settings page with Local chosen and a button to download its models">
</p>

## Using EchoType

- **Dictate** with <kbd>⌥</kbd><kbd>D</kbd>, and press it again to finish.
  <kbd>Esc</kbd> throws the recording away. Cleanup joins sentences split by pauses and
  removes phrases you take back. A recording can be up to 20 minutes long.
- **No text field selected?** The overlay offers a **Copy** button for a few seconds, and
  **Copy Last Dictation** stays in the menu.
- **Transcription failed?** The recording is kept until your next dictation. Choose
  **Try Again** in the overlay or **Transcribe Last Recording Again** in the menu. You can
  switch providers first.
- **Read aloud** by selecting text and pressing <kbd>⌥</kbd><kbd>S</kbd>.
  <kbd>Space</kbd> pauses and <kbd>Esc</kbd> stops.
- **Keyterms** on the **Dictation** page help it spell names and jargon.
- **The overlay** grows out of the notch, or floats as a capsule at the top or bottom of
  the screen. Choose on the **General** page. Displays without a notch show the capsule.

<p align="center">
  <img src="docs/images/capsule.png" width="520" alt="The same recording shown in a glass capsule instead">
</p>

### Let agents speak

EchoType includes an MCP server with a `speak` tool, so agents can read to you. Open
**Settings → Agents**, copy the command for Claude Code or Codex, run it in a terminal,
then start a new agent session. Keep EchoType running. The page also has optional
instructions to copy into your agent's instruction file.

With those instructions, agents also speak a sentence or two when they finish something
long or need you. These updates never interrupt a dictation or another reading. Turn off
**Spoken Updates** in the menu to silence them; replies you ask for are still spoken.

## Development

You need macOS 26 or later and Xcode 27. Running EchoType also needs an Apple
Development signing certificate in your Keychain. A signed app bundle lets macOS
keep microphone and accessibility permissions between builds.

Install Xcode's Metal Toolchain once for the local cleanup runtime:

```sh
xcodebuild -downloadComponent MetalToolchain
```

```sh
./scripts/run.sh              # build, sign and launch .build/EchoType.app
swift test
./scripts/install.sh          # build a release and replace /Applications/EchoType.app
```

`run.sh` and `install.sh` quit running copies of EchoType before launching the new
build. If you have multiple signing certificates, set `ECHOTYPE_SIGNING_IDENTITY`.
Use `security find-identity -v -p codesigning` to list them.

Tests and `swift build -c release --product EchoTypeApp` need no signing certificate.
To try the real providers on a recording of your own, set `ECHOTYPE_RECORDING` to its path,
and `XAI_API_KEY` for xAI, then run `swift test --filter LiveTests`.

`EchoTypeCore` contains the providers, cleanup, settings and MCP server. `EchoTypeApp`
contains the AppKit and SwiftUI app, and its `Controller` is the place to start reading.
For more detail:

- [How EchoType works now](docs/decisions/0027-record-then-transcribe.md)
- [All decisions](docs/decisions/README.md)
- [Local model storage](docs/local-models.md)
- [Packaging and releasing a DMG](docs/releasing.md)
