import CryptoKit
import Foundation

enum ModelStoreError: LocalizedError {
  case badStatus(Int, URL?)
  case damaged(path: String)
  case diskFull(needed: Int64)

  var errorDescription: String? {
    switch self {
    case .badStatus(let status, let url): "HTTP \(status) from \(url?.host() ?? "the server")"
    case .damaged(let path): "\(path) did not arrive intact. Try again"
    case .diskFull(let needed): "Free \(needed.formatted(.byteCount(style: .file))) on this disk and try again"
    }
  }
}

/// Downloads pinned models into one directory.
///
/// A model's files are fetched and verified one by one into `Incomplete/`, then the whole
/// directory is renamed into place. So an installed directory always holds every verified file,
/// whatever interrupted an earlier download, and a retry resumes after the last file that
/// verified.
struct ModelStore: Sendable {
  static let defaultRoot = URL.applicationSupportDirectory.appending(path: "EchoType/Models", directoryHint: .isDirectory)
  /// Earlier versions' models that nothing uses now.
  private static let retired = [
    "parakeet-unified-en-0.6b-640ms-int8-d32e972dd4315f1dc3f6be28fb2aab0ab3e80358",
    "silero-vad-256ms-v6.2.1-b419383c55c110e2c9271fa6ee0ea83d03c70d96",
  ]

  var root = defaultRoot
  var source = ModelDownloadSource.live

  func directory(_ manifest: ModelManifest) -> URL {
    root.appending(path: manifest.directoryName, directoryHint: .isDirectory)
  }

  private func incomplete(_ manifest: ModelManifest) -> URL {
    root.appending(path: "Incomplete/\(manifest.directoryName)", directoryHint: .isDirectory)
  }

  /// Compares sizes only, since hashing takes seconds. `install` checks the contents.
  func isInstalled(_ manifest: ModelManifest) -> Bool {
    manifest.files.allSatisfy { size(directory(manifest).appending(path: $0.path)) == $0.size }
  }

  /// Installs every model, replacing any that is damaged, and reports the fraction done.
  func install(_ manifests: [ModelManifest], progress: @escaping @Sendable (Double) -> Void) async throws {
    let missing = manifests.filter { !isInstalled($0) }.reduce(0) { total, manifest in
      total + manifest.files.reduce(0) {
        $0 + (size(incomplete(manifest).appending(path: $1.path)) == $1.size ? 0 : $1.size)
      }
    }
    if let free = availableBytes, free < missing { throw ModelStoreError.diskFull(needed: missing - free) }

    let total = Double(manifests.reduce(0) { $0 + $1.totalBytes })
    var done: Int64 = 0
    for manifest in manifests {
      let before = done
      try await install(manifest) { progress(Double(before + $0) / total) }
      done += manifest.totalBytes
      progress(Double(done) / total)
    }
    for name in Self.retired { try? FileManager.default.removeItem(at: root.appending(path: name)) }
  }

  func remove(_ manifest: ModelManifest) throws {
    for name in Self.retired { try? FileManager.default.removeItem(at: root.appending(path: name)) }
    for directory in [directory(manifest), incomplete(manifest)]
    where FileManager.default.fileExists(atPath: directory.path) {
      try FileManager.default.removeItem(at: directory)
    }
  }

  private func install(_ manifest: ModelManifest, progress: @escaping @Sendable (Int64) -> Void) async throws {
    let files = FileManager.default
    let installed = directory(manifest), incomplete = incomplete(manifest)
    if files.fileExists(atPath: installed.path) {
      if manifest.files.allSatisfy({ isIntact(installed.appending(path: $0.path), $0) }) { return }
      try files.removeItem(at: installed)
    }
    var done: Int64 = 0
    for file in manifest.files {
      try Task.checkCancellation()
      let destination = incomplete.appending(path: file.path)
      if !isIntact(destination, file) {
        let partial = destination.appendingPathExtension("part")
        for stale in [destination, partial] { try? files.removeItem(at: stale) }
        try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let before = done
        try await source.fetch(manifest.downloadURL(for: file), partial) { progress(before + $0) }
        try Task.checkCancellation()
        guard isIntact(partial, file) else {
          try? files.removeItem(at: partial)
          throw ModelStoreError.damaged(path: file.path)
        }
        try files.moveItem(at: partial, to: destination)
      }
      done += file.size
      progress(done)
    }
    try files.moveItem(at: incomplete, to: installed)
  }

  private func isIntact(_ url: URL, _ file: ModelManifest.File) -> Bool {
    guard size(url) == file.size, let handle = try? FileHandle(forReadingFrom: url) else { return false }
    defer { try? handle.close() }
    var hash = SHA256()
    while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty { hash.update(data: chunk) }
    return hash.finalize().map { String(format: "%02x", $0) }.joined() == file.sha256
  }

  private func size(_ url: URL) -> Int64? {
    try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64
  }

  private var availableBytes: Int64? {
    try? URL.applicationSupportDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
      .volumeAvailableCapacityForImportantUsage
  }
}

/// Points a runtime's fixed path at a model directory. A link into EchoType's store, such as one to
/// an earlier or removed model, is replaced. Anything else there belongs to another install, so it
/// is left alone and loading fails.
func link(_ link: URL, to directory: URL, store: URL = ModelStore.defaultRoot) throws {
  let files = FileManager.default
  if let path = try? files.destinationOfSymbolicLink(atPath: link.path) {
    let target = URL(fileURLWithPath: path, relativeTo: link.deletingLastPathComponent())
    if target.resolvingSymlinksInPath().path == directory.resolvingSymlinksInPath().path { return }
    guard target.deletingLastPathComponent().resolvingSymlinksInPath().path == store.resolvingSymlinksInPath().path
    else { throw ProviderError.failed("\(link.path) belongs to another app. Move it and try again") }
    try files.removeItem(at: link)
  } else if files.fileExists(atPath: link.path) {
    throw ProviderError.failed("\(link.path) belongs to another app. Move it and try again")
  }
  try files.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
  try files.createSymbolicLink(at: link, withDestinationURL: directory)
}
