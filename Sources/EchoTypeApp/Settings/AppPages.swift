import AVFoundation
import ApplicationServices
import EchoTypeCore
import ServiceManagement
import SwiftUI

struct GeneralPage: View {
  @Bindable var store: SettingsStore

  var body: some View {
    Form {
      Section {
        Picker(selection: $store.settings.overlayStyle) {
          Text("Notch").tag(UserSettings.OverlayStyle.notch)
          Text("Capsule").tag(UserSettings.OverlayStyle.capsule)
        } label: {
          Text("Overlay")
          Text("Displays without a notch always show the capsule.")
        }
        Picker("Capsule position", selection: $store.settings.capsulePosition) {
          Text("Bottom").tag(UserSettings.CapsulePosition.bottom)
          Text("Top").tag(UserSettings.CapsulePosition.top)
        }
      }
      Section {
        LoginToggle()
      }
      PermissionsSection()
      Section {
        LabeledContent("Version") {
          Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
          Link("Releases", destination: URL(string: "https://github.com/AidanZealley/echotype/releases")!)
        }
      }
    }
  }
}

/// Mirrors the system's own record, which the user can also change in System Settings, so nothing is
/// stored here.
private struct LoginToggle: View {
  @State private var status = SMAppService.Status.notRegistered
  @State private var error: String?

  var body: some View {
    Toggle(isOn: Binding(get: { status == .enabled || status == .requiresApproval }, set: set)) {
      Text("Launch at login")
      if let error {
        Text(error)
      } else if status == .requiresApproval {
        Text("Allow EchoType in System Settings > General > Login Items.")
      }
    }
    .onAppear { status = SMAppService.mainApp.status }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      status = SMAppService.mainApp.status
    }
  }

  private func set(_ enabled: Bool) {
    do {
      if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
      error = nil
    } catch { self.error = error.localizedDescription }
    status = SMAppService.mainApp.status
  }
}

private struct PermissionsSection: View {
  @State private var microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
  @State private var accessibility = AXIsProcessTrusted()

  var body: some View {
    Section {
      row("Microphone", "To hear your dictation.", granted: microphone, pane: "Privacy_Microphone")
      row("Accessibility", "To paste into other apps and read their selection.", granted: accessibility, pane: "Privacy_Accessibility")
    }
    // Coming back from System Settings shows what changed there.
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
      accessibility = AXIsProcessTrusted()
    }
  }

  private func row(_ title: String, _ purpose: String, granted: Bool, pane: String) -> some View {
    LabeledContent {
      if granted {
        Text("Allowed")
      } else {
        Button("Open System Settings…") {
          NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
        }
      }
    } label: {
      Text(title)
      Text(purpose)
    }
  }
}

/// Commands and instructions to copy. EchoType never edits another tool's configuration.
struct AgentsPage: View {
  private static let instructions = """
    ## EchoType

    When asked to reply, respond, or read an answer with or using EchoType:

    1. Prepare the full written answer at its normal level of detail.
    2. Before sending it, find and call the `speak` tool on the EchoType MCP server once. Speak a separate short summary, unless asked to hear the whole answer.
    3. Send the full written answer without shortening it for speech.

    Also speak without being asked, with `unprompted` set to true, in these two cases:

    - You finished work that took more than a couple of minutes. Say what is done and anything that went wrong.
    - You cannot continue until I answer or do something. Say what you need.

    Keep it to one or two sentences, and speak just before the written message it is about. Stay silent for everything else, and in subagents. If `speak` turns an update down, carry on without retrying or mentioning it.

    EchoType is an MCP server, not a desktop app.
    """

  /// Names the running copy, so the commands stay right if it moves.
  private var app: String { "'\(Bundle.main.executablePath ?? "/Applications/EchoType.app/Contents/MacOS/EchoTypeApp")'" }

  var body: some View {
    Form {
      Section {
        row("Claude Code", "claude mcp add --scope user echotype -- \(app) --mcp")
        row("Codex", "codex mcp add echotype -- \(app) --mcp")
      } header: {
        Text("Let an agent speak")
      } footer: {
        Text("Run one of these once in a terminal, then start a new agent session.")
      }
      Section {
        LabeledContent {
          copy(Self.instructions)
        } label: {
          Text("Agent instructions")
          Text("Optional. Paste them into a file such as CLAUDE.md or AGENTS.md.")
        }
      }
    }
  }

  private func row(_ name: String, _ command: String) -> some View {
    LabeledContent {
      copy(command)
    } label: {
      Text(name)
      Text(command).textSelection(.enabled)
    }
  }

  private func copy(_ text: String) -> some View {
    Button("Copy") {
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(text, forType: .string)
    }
  }
}
