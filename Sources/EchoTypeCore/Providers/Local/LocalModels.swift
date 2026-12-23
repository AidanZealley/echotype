import Dispatch
import Foundation
import Observation

/// One feature's models: the only owner of their download, their place in memory and their
/// removal.
///
/// `work` is the single task that downloads or loads. Its finished value is what keeps the models
/// in memory, so dropping it unloads them, and a dictation or reading still using them keeps its
/// own reference until it ends.
@MainActor @Observable final class LocalModels<Loaded: Sendable>: ModelSetup {
  private(set) var status: ModelStatus
  let parts: [ModelPart]
  @ObservationIgnored private let manifests: [ModelManifest]
  @ObservationIgnored private let store: ModelStore
  @ObservationIgnored private let load: @Sendable ([URL]) async throws -> Loaded
  @ObservationIgnored private var work: Task<Loaded, any Error>?
  @ObservationIgnored private let memoryPressure = DispatchSource.makeMemoryPressureSource(eventMask: .critical, queue: .main)

  init(_ manifests: [ModelManifest], store: ModelStore = ModelStore(), load: @escaping @Sendable ([URL]) async throws -> Loaded) {
    self.manifests = manifests
    self.store = store
    self.load = load
    parts = manifests.map(\.part)
    status = manifests.allSatisfy(store.isInstalled) ? .installed : .missing
    // The next use loads the models again. A 16 GB Mac reaches warning pressure with every model
    // loaded, so only critical pressure unloads them.
    memoryPressure.setEventHandler { [weak self] in
      MainActor.assumeIsolated { if self?.status == .ready { self?.stop() } }
    }
    memoryPressure.activate()
  }

  isolated deinit { memoryPressure.cancel() }

  private var isInstalled: Bool { manifests.allSatisfy(store.isInstalled) }

  /// The models, loading them first if they are not in memory.
  func loaded() async throws -> Loaded {
    if case .downloading = status { throw ProviderError.failed("The Local models are still downloading") }
    guard isInstalled else { throw ProviderError.failed("Download the Local models in EchoType Settings") }
    if work == nil { begin(downloading: false) }
    return try await work!.value
  }

  func keepLoaded(_ keep: Bool) {
    if case .downloading = status { return }
    if keep, status == .installed { begin(downloading: false) }
    if !keep, work != nil { stop() }
  }

  func download() { begin(downloading: true) }

  func cancel() { stop() }

  func remove() {
    stop()
    do {
      for manifest in manifests { try store.remove(manifest) }
      status = .missing
    } catch { status = .failed(error.localizedDescription) }
  }

  private func stop() {
    work?.cancel()
    work = nil
    status = isInstalled ? .installed : .missing
  }

  /// Only the latest task writes `status`: a replaced one is cancelled first, and checks for that
  /// each time it returns to this actor.
  private func begin(downloading: Bool) {
    let previous = work
    previous?.cancel()
    status = downloading ? .downloading(0) : .loading
    work = Task { [manifests, store, load] in
      // Cancellation is cooperative, so a replaced download may still be writing the same files.
      _ = await previous?.result
      do {
        try Task.checkCancellation()
        if downloading {
          let (progress, report) = AsyncStream.makeStream(of: Double.self, bufferingPolicy: .bufferingNewest(1))
          async let installed: Void = {
            defer { report.finish() }
            try await store.install(manifests) { report.yield($0) }
          }()
          for await fraction in progress where !Task.isCancelled { status = .downloading(fraction) }
          try await installed
          try Task.checkCancellation()
          status = .loading
        }
        let loaded = try await load(manifests.map(store.directory))
        try Task.checkCancellation()
        status = .ready
        return loaded
      } catch {
        if !Task.isCancelled {
          work = nil
          status = .failed(error.localizedDescription)
        }
        throw error
      }
    }
  }
}
