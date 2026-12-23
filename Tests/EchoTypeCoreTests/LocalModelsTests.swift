import Foundation
import Synchronization
import Testing

@testable import EchoTypeCore

@Suite(.timeLimit(.minutes(1))) @MainActor struct LocalModelsTests {
  final class Runtime: Sendable {}

  let root = URL.temporaryDirectory.appending(path: "LocalModelsTests-\(UUID().uuidString)")
  let contents = ["a.bin": Data(repeating: 1, count: 100)]

  private func cleanUp() { try? FileManager.default.removeItem(at: root) }

  private func models(
    _ fake: FakeDownloads? = nil, load: @escaping @Sendable ([URL]) async throws -> Runtime = { _ in Runtime() }
  ) -> LocalModels<Runtime> {
    let store = ModelStore(root: root, source: (fake ?? FakeDownloads(contents)).source)
    return LocalModels([FakeDownloads.manifest(contents)], store: store, load: load)
  }

  private func settle(_ models: LocalModels<Runtime>, until done: @escaping @Sendable (ModelStatus) -> Bool) async {
    for await status in Observations({ models.status }) where done(status) { return }
  }

  @Test("A download shows its progress, then loads")
  func download() async throws {
    defer { cleanUp() }
    let fake = FakeDownloads(contents, holding: "a.bin")
    let models = models(fake)
    #expect(models.status == .missing)
    await #expect(throws: ProviderError.self) { try await models.loaded() }
    models.download()
    await settle(models) { $0 == .downloading(0.5) }
    fake.release.continuation.yield()
    await settle(models) { $0 == .ready }
    _ = try await models.loaded()
  }

  @Test("Cancelling a download leaves it missing, and starting again finishes it")
  func cancel() async {
    defer { cleanUp() }
    let fake = FakeDownloads(contents, holding: "a.bin")
    let models = models(fake)
    models.download()
    await settle(models) { $0 == .downloading(0.5) }
    models.cancel()
    #expect(models.status == .missing)
    models.download()
    fake.release.continuation.yield()
    fake.release.continuation.yield()
    fake.release.continuation.finish()
    await settle(models) { $0 == .ready }
  }

  @Test("Uses that overlap share one load, and unloading makes the next one load again")
  func loading() async throws {
    defer { cleanUp() }
    let loads = Mutex(0)
    let models = models { _ in loads.withLock { $0 += 1 }; return Runtime() }
    models.download()
    await settle(models) { $0 == .ready }
    async let first = models.loaded()
    async let second = models.loaded()
    #expect(try await first === second)
    #expect(loads.withLock { $0 } == 1)

    models.keepLoaded(false)
    #expect(models.status == .installed)
    _ = try await models.loaded()
    #expect(loads.withLock { $0 } == 2)
  }

  @Test("Unloading frees the models once nothing is using them")
  func unloading() async throws {
    defer { cleanUp() }
    let models = models()
    models.download()
    await settle(models) { $0 == .ready }
    var inUse: Runtime? = try await models.loaded()
    weak let runtime = inUse
    models.keepLoaded(false)
    #expect(runtime != nil)
    inUse = nil
    for _ in 0..<100 where runtime != nil { try await Task.sleep(for: .milliseconds(5)) }
    #expect(runtime == nil)
  }

  @Test("A failed load says why, and the next use tries again")
  func failure() async throws {
    defer { cleanUp() }
    let broken = Mutex(true)
    let models = models { _ in
      if broken.withLock({ $0 }) { throw ProviderError.failed("Bad weights") }
      return Runtime()
    }
    models.download()
    await settle(models) { if case .failed = $0 { true } else { false } }
    broken.withLock { $0 = false }
    _ = try await models.loaded()
    #expect(models.status == .ready)
  }

  @Test("Removing deletes the files")
  func remove() async {
    defer { cleanUp() }
    let models = models()
    models.download()
    await settle(models) { $0 == .ready }
    models.remove()
    #expect(models.status == .missing)
    await #expect(throws: ProviderError.self) { try await models.loaded() }
  }
}
