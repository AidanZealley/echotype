import CryptoKit
import Foundation
import Synchronization
import Testing

@testable import EchoTypeCore

/// Serves file contents by name and counts fetches. It can fail one file, as an interrupted
/// download would, or hold one half-written until released.
final class FakeDownloads: Sendable {
  let contents: [String: Data]
  let failing: Mutex<String?>
  let fetched = Mutex<[String]>([])
  let holding: String?
  let held = AsyncStream.makeStream(of: Void.self)
  let release = AsyncStream.makeStream(of: Void.self)

  init(_ contents: [String: Data], failing: String? = nil, holding: String? = nil) {
    self.contents = contents
    self.failing = Mutex(failing)
    self.holding = holding
  }

  var source: ModelDownloadSource {
    ModelDownloadSource { [self] url, destination, progress in
      let name = url.lastPathComponent
      fetched.withLock { $0.append(name) }
      if failing.withLock({ $0 }) == name { throw CocoaError(.fileReadUnknown) }
      let data = contents[name]!
      if holding == name {
        try data.prefix(data.count / 2).write(to: destination)
        progress(Int64(data.count / 2))
        held.continuation.yield()
        for await _ in release.stream { break }
      }
      try data.write(to: destination)
    }
  }

  static func manifest(_ contents: [String: Data]) -> ModelManifest {
    ModelManifest(
      name: "test", repository: "owner/test", revision: "abc123", license: "MIT",
      files: contents.sorted { $0.key < $1.key }.map { name, data in
        .init(
          path: name, size: Int64(data.count),
          sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
      })
  }
}

@Suite(.timeLimit(.minutes(1))) struct ModelStoreTests {
  let root = URL.temporaryDirectory.appending(path: "ModelStoreTests-\(UUID().uuidString)")
  let contents = ["a.bin": Data(repeating: 1, count: 100), "b.json": Data(repeating: 2, count: 50)]

  private func cleanUp() { try? FileManager.default.removeItem(at: root) }

  @Test("Installing fetches every file and reports progress up to the end")
  func install() async throws {
    defer { cleanUp() }
    let fake = FakeDownloads(contents), store = ModelStore(root: root, source: fake.source)
    let model = FakeDownloads.manifest(contents), progress = Mutex<[Double]>([])
    #expect(!store.isInstalled(model))
    try await store.install([model]) { fraction in progress.withLock { $0.append(fraction) } }
    #expect(store.isInstalled(model))
    #expect(try Data(contentsOf: store.directory(model).appending(path: "a.bin")) == contents["a.bin"])
    #expect(progress.withLock { $0.last } == 1)
    #expect(progress.withLock { $0 == $0.sorted() })
  }

  @Test("A file that does not match its checksum installs nothing")
  func mismatch() async {
    defer { cleanUp() }
    var corrupted = contents
    corrupted["b.json"] = Data(repeating: 9, count: 50)
    let store = ModelStore(root: root, source: FakeDownloads(corrupted).source)
    let model = FakeDownloads.manifest(contents)
    await #expect(throws: ModelStoreError.self) { try await store.install([model]) { _ in } }
    #expect(!FileManager.default.fileExists(atPath: store.directory(model).path))
  }

  @Test("A damaged install is downloaded again")
  func damaged() async throws {
    defer { cleanUp() }
    let fake = FakeDownloads(contents), store = ModelStore(root: root, source: fake.source)
    let model = FakeDownloads.manifest(contents)
    try await store.install([model]) { _ in }
    try Data(repeating: 9, count: 100).write(to: store.directory(model).appending(path: "a.bin"))
    try await store.install([model]) { _ in }
    #expect(try Data(contentsOf: store.directory(model).appending(path: "a.bin")) == contents["a.bin"])
  }

  @Test("A retry fetches only what an interrupted download was missing")
  func resumes() async throws {
    defer { cleanUp() }
    let fake = FakeDownloads(contents, failing: "b.json"), store = ModelStore(root: root, source: fake.source)
    let model = FakeDownloads.manifest(contents)
    await #expect(throws: (any Error).self) { try await store.install([model]) { _ in } }
    #expect(!store.isInstalled(model))
    fake.failing.withLock { $0 = nil }
    try await store.install([model]) { _ in }
    #expect(store.isInstalled(model))
    #expect(fake.fetched.withLock { $0 } == ["a.bin", "b.json", "b.json"])
  }

  @Test("Removing deletes the install and any partial download")
  func remove() async throws {
    defer { cleanUp() }
    let store = ModelStore(root: root, source: FakeDownloads(contents).source)
    let model = FakeDownloads.manifest(contents)
    try await store.install([model]) { _ in }
    try store.remove(model)
    #expect(!store.isInstalled(model))
    try store.remove(model)
  }
}
