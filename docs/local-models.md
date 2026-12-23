# Local model storage

[0026](decisions/0026-local-model-stack.md) explains the choice of models and
[0027](decisions/0027-record-then-transcribe.md) how they are loaded.

Models live in `~/Library/Application Support/EchoType/Models/`, one folder per model named
after its revision. A download is written to `Incomplete/` there, each file is checked
against its SHA-256, and the finished folder is moved into place. A download that stops
part way resumes after the last file that was checked.

Loading also creates one link outside that folder, because FluidAudio looks for the
keyterm model at a fixed path:
`~/Library/Application Support/FluidAudio/Models/parakeet-ctc-110m-coreml`. EchoType
replaces that link only if it points into EchoType's own folder. If anything else is there,
it is left alone and loading fails with an explanation.

**Remove…** in Settings deletes a feature's models and any partial download. Before
uninstalling EchoType, use it for both features. If the app is already gone, delete the
`Models` folder, and the link if it points there. macOS manages its own cache of compiled
Core ML models, which EchoType does not touch.
