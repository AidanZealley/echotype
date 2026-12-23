import EchoTypeCore
import Foundation
import Observation
import Security

/// Each provider's API key: the Keychain items and the app's only copy of them.
///
/// The Keychain is read once, at launch. Every call to it can wait on a prompt, so they all run off
/// the main actor.
@MainActor @Observable final class KeyStore {
  /// Nil until the Keychain has answered.
  private(set) var keys: [ProviderID: String]?
  @ObservationIgnored private var reading: Task<Void, Never>?

  init() {
    reading = Task {
      let stored = await Task.detached {
        ProviderID.allCases.reduce(into: [:]) { $0[$1] = Keychain.key(for: $1) }
      }.value
      keys = stored
    }
  }

  /// Tests and previews.
  init(keys: [ProviderID: String]) { self.keys = keys }

  func key(for provider: ProviderID) async -> String? {
    await reading?.value
    return keys?[provider]
  }

  /// Saves `key`, or removes the stored one for nil. Returns whether that worked.
  func set(_ key: String?, for provider: ProviderID) async -> Bool {
    await reading?.value
    let done = await Task.detached {
      if let key { Keychain.save(key, for: provider) } else { Keychain.remove(for: provider) }
    }.value
    if done { keys?[provider] = key }
    return done
  }
}

/// One generic password item for each provider, whose account is the provider's id.
private enum Keychain {
  private static func query(_ provider: ProviderID) -> [CFString: Any] {
    [
      kSecClass: kSecClassGenericPassword, kSecAttrService: "com.aidanzealley.echotype",
      kSecAttrAccount: provider.rawValue,
    ]
  }

  static func key(for provider: ProviderID) -> String? {
    var query = query(provider)
    query[kSecReturnData] = true
    var result: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data,
      let key = String(data: data, encoding: .utf8), !key.isEmpty
    else { return nil }
    return key
  }

  /// Updates an existing item, so changing the key keeps the access it was given.
  static func save(_ key: String, for provider: ProviderID) -> Bool {
    let query = query(provider), data = [kSecValueData: Data(key.utf8)]
    let status = SecItemUpdate(query as CFDictionary, data as CFDictionary)
    guard status == errSecItemNotFound else { return status == errSecSuccess }
    return SecItemAdd(query.merging(data) { $1 } as CFDictionary, nil) == errSecSuccess
  }

  static func remove(for provider: ProviderID) -> Bool {
    [errSecSuccess, errSecItemNotFound].contains(SecItemDelete(query(provider) as CFDictionary))
  }
}
