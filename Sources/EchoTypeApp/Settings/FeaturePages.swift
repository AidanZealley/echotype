import AVFoundation
import EchoTypeCore
import SwiftUI

struct DictationPage: View {
  @Bindable var store: SettingsStore
  let keys: KeyStore

  var body: some View {
    Form {
      Section {
        ProviderRows(feature: .dictation, selection: $store.settings.dictationProvider, keys: keys)
      } footer: {
        Text("Press ⌥D to start and again to finish. Escape cancels.")
      }
      Section {
        MicrophonePicker(selection: $store.settings.inputDeviceID)
      }
      Section {
        KeytermField(terms: $store.settings.keyterms)
      } header: {
        Text("Keyterms")
      } footer: {
        Text("Names and terms to spell as you write them. Press Return after each one.")
      }
    }
  }
}

struct ReadAloudPage: View {
  @Bindable var store: SettingsStore
  let keys: KeyStore

  private var provider: Provider { Provider[store.settings.readAloudProvider] }
  private var reading: Binding<UserSettings.Reading> {
    Binding(
      get: { store.settings.reading(for: provider) },
      set: { store.settings.reading[provider.id.rawValue] = $0 })
  }

  var body: some View {
    Form {
      Section {
        ProviderRows(feature: .readAloud, selection: $store.settings.readAloudProvider, keys: keys)
      } footer: {
        Text("Select text and press ⌥S. Space pauses and Escape stops.")
      }
      Section {
        Picker("Voice", selection: reading.voice) {
          ForEach(provider.voice.voices) { Text($0.name).tag($0.id) }
        }
        let speed = reading.wrappedValue.speed.formatted(.number.precision(.fractionLength(1))) + "×"
        LabeledContent("Speed") {
          HStack {
            Slider(value: reading.speed, in: provider.voice.speedRange, step: 0.1)
              .labelsHidden()
              .accessibilityLabel("Speed")
              .accessibilityValue(speed)
            Text(speed).monospacedDigit()
          }
        }
      }
    }
  }
}

/// The provider, and whatever the chosen one needs before the feature works.
private struct ProviderRows: View {
  let feature: Feature
  @Binding var selection: ProviderID
  let keys: KeyStore

  var body: some View {
    let provider = Provider[selection]
    Picker(selection: $selection) {
      ForEach(ProviderID.allCases, id: \.self) { Text(Provider[$0].name).tag($0) }
    } label: {
      Text("Provider")
      Text(provider.summary)
    }
    if let placeholder = provider.keyPlaceholder {
      KeyRow(provider: provider, placeholder: placeholder, keys: keys)
    }
    if let models = provider.models[feature] {
      ModelsRow(models: models)
    }
  }
}

/// A saved key is never shown, only enough of its end to recognise it.
private struct KeyRow: View {
  let provider: Provider
  let placeholder: String
  let keys: KeyStore
  @State private var draft = ""
  @State private var isSaving = false
  @State private var failed = false
  @State private var isConfirming = false

  var body: some View {
    LabeledContent {
      if keys.keys == nil {
        ProgressView().controlSize(.small)
      } else if let key = keys.keys?[provider.id] {
        Text("••••\(key.suffix(4))").monospaced()
        Button("Remove…") { isConfirming = true }
      } else {
        SecureField("API key", text: $draft, prompt: Text(placeholder)).labelsHidden().onSubmit(save)
        Button("Save", action: save).disabled(entered.isEmpty)
      }
    } label: {
      Text("API key")
      if failed { Label("The Keychain refused the change", systemImage: "exclamationmark.triangle.fill") }
    }
    .disabled(isSaving)
    .confirmationDialog("Remove the \(provider.name) API key?", isPresented: $isConfirming) {
      Button("Remove", role: .destructive) { set(nil) }
    } message: {
      Text("Dictation and reading with \(provider.name) stop working until you add one again.")
    }
  }

  private var entered: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

  private func save() { if !entered.isEmpty { set(entered) } }

  private func set(_ key: String?) {
    isSaving = true
    Task {
      failed = await !keys.set(key, for: provider.id)
      if !failed { draft = "" }
      isSaving = false
    }
  }
}

/// One feature's models: download, progress and removal.
private struct ModelsRow: View {
  let models: any ModelSetup
  @State private var isConfirming = false

  private var size: String {
    models.parts.reduce(0) { $0 + $1.bytes }.formatted(.byteCount(style: .file))
  }

  var body: some View {
    LabeledContent {
      switch models.status {
      case .missing: Button("Download", action: models.download)
      case .downloading: Button("Cancel", action: models.cancel)
      case .loading: ProgressView().controlSize(.small)
      case .installed, .ready: Button("Remove…") { isConfirming = true }
      case .failed: Button("Try Again", action: models.download)
      }
    } label: {
      Text("Models")
      switch models.status {
      case .missing: Text("\(size) to download.")
      case .downloading(let fraction):
        ProgressView(value: fraction)
        Text("\(fraction.formatted(.percent.precision(.fractionLength(0)))) of \(size)")
      case .loading: Text("Loading. The first time takes about a minute.")
      case .installed, .ready: Text("Ready. Using \(size) of disk space.")
      case .failed(let message): Label(message, systemImage: "exclamationmark.triangle.fill")
      }
    }
    .confirmationDialog("Remove the models?", isPresented: $isConfirming) {
      Button("Remove", role: .destructive, action: models.remove)
    } message: {
      Text("This frees \(size). You can download them again at any time.")
    }
    LabeledContent("Licences") {
      Menu("Sources") {
        ForEach(models.parts) { Link("\($0.name), \($0.license)", destination: $0.source) }
        if let notices = Bundle.main.resourceURL?.appending(path: "Licenses") {
          Divider()
          Button("Bundled Notices") { NSWorkspace.shared.open(notices) }
        }
      }
      .fixedSize()
    }
  }
}

/// An unplugged microphone stays chosen, and dictation uses the system's until it is back.
private struct MicrophonePicker: View {
  @Binding var selection: String?
  @State private var microphones: [(id: String, name: String)] = []

  var body: some View {
    Picker("Microphone", selection: $selection) {
      Text("System default").tag(String?.none)
      ForEach(microphones, id: \.id) { Text($0.name).tag(String?.some($0.id)) }
      if let selection, !microphones.contains(where: { $0.id == selection }) {
        Text("Not connected").tag(String?.some(selection))
      }
    }
    // Listing them asks every device, so it stays off the main actor.
    .task {
      microphones = await Task.detached {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified)
          .devices.map { ($0.uniqueID, $0.localizedName) }
      }.value
    }
  }
}

/// AppKit's own token field, which SwiftUI has no version of.
private struct KeytermField: NSViewRepresentable {
  @Binding var terms: [String]

  func makeNSView(context: Context) -> NSTokenField {
    let field = NSTokenField()
    field.delegate = context.coordinator
    field.placeholderString = "ShadCN, Zustand, TanStack"
    field.cell?.wraps = true
    field.cell?.isScrollable = false
    field.setAccessibilityLabel("Keyterms")
    return field
  }

  func updateNSView(_ field: NSTokenField, context: Context) {
    context.coordinator.terms = $terms
    if field.currentEditor() == nil, field.objectValue as? [String] != terms { field.objectValue = terms }
  }

  /// Grows with its rows of tokens.
  func sizeThatFits(_ proposal: ProposedViewSize, nsView field: NSTokenField, context: Context) -> CGSize? {
    guard let width = proposal.width, width.isFinite, let cell = field.cell else { return nil }
    let height = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)).height
    return CGSize(width: width, height: max(height, field.intrinsicContentSize.height))
  }

  func makeCoordinator() -> Coordinator { Coordinator(terms: $terms) }

  @MainActor final class Coordinator: NSObject, NSTokenFieldDelegate {
    var terms: Binding<[String]>
    init(terms: Binding<[String]>) { self.terms = terms }

    func controlTextDidChange(_ notification: Notification) { save(notification) }
    func controlTextDidEndEditing(_ notification: Notification) { save(notification) }

    private func save(_ notification: Notification) {
      guard let field = notification.object as? NSTokenField else { return }
      let entered = (field.objectValue as? [String] ?? [])
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
      if entered != terms.wrappedValue { terms.wrappedValue = entered }
    }
  }
}
