import Flutter
import Foundation
import Security

/// The recovery key store's native side: generic-password Keychain items
/// filed under one service, each named by its account. The Dart side is
/// `SecureRecoveryKeyStore` in `lib/data/security/recovery_key_store.dart`.
///
/// `read`, `write` and `delete` handle this-device-only items, readable
/// while the device is unlocked. They never sync, and a backup restored
/// onto another device doesn't bring them. `readSynced`, `writeSynced` and
/// `deleteSynced` handle iCloud Keychain items, which reach the user's
/// other Apple devices when iCloud Keychain is on.
///
/// The Keychain calls run on a serial queue, in the order they arrive, and
/// each answers on the main thread.
final class KeychainStore: NSObject, FlutterPlugin {
  private static let channelName = "io.resengi.docket/key-store"
  private static let service = "io.resengi.docket.recovery-key"

  private let queue = DispatchQueue(label: "io.resengi.docket.key-store")

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: channelName,
      binaryMessenger: registrar.messenger()
    )
    registrar.addMethodCallDelegate(KeychainStore(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let arguments = call.arguments as? [String: Any]
    let item = arguments?["item"] as? String
    let value = arguments?["value"] as? String
    switch call.method {
    case "read":
      guard let item else {
        result(Self.badArguments(call.method))
        return
      }
      run(result) { try Self.read(item) }
    case "write", "writeSynced":
      guard let item, let value else {
        result(Self.badArguments(call.method))
        return
      }
      let synced = call.method == "writeSynced"
      run(result) {
        try Self.write(value, as: item, synced: synced)
        return nil
      }
    case "delete", "deleteSynced":
      guard let item else {
        result(Self.badArguments(call.method))
        return
      }
      let synced = call.method == "deleteSynced"
      run(result) {
        try Self.delete(item, synced: synced)
        return nil
      }
    case "readSynced":
      run(result) { try Self.readSynced() }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Runs [operation] on the Keychain queue, then answers with what it
  /// returns or with the error it throws.
  private func run(_ result: @escaping FlutterResult, _ operation: @escaping () throws -> Any?) {
    queue.async {
      let reply: Any?
      do {
        reply = try operation()
      } catch let error as KeychainError {
        reply = FlutterError(code: "keychain", message: error.message, details: Int(error.status))
      } catch {
        reply = FlutterError(code: "keychain", message: String(describing: error), details: nil)
      }
      DispatchQueue.main.async { result(reply) }
    }
  }

  /// The query that finds [item], or every item when it is nil, among the
  /// synced or the this-device-only items.
  private static func baseQuery(_ item: String?, synced: Bool) -> [CFString: Any] {
    var query: [CFString: Any] = [
      kSecClass: kSecClassGenericPassword,
      kSecAttrService: service,
      kSecAttrSynchronizable: synced,
    ]
    if let item {
      query[kSecAttrAccount] = item
    }
    return query
  }

  /// The this-device-only item's value, or nil when there is none. A value
  /// that isn't UTF-8 text is no key, so it reads as none.
  private static func read(_ item: String) throws -> String? {
    var query = baseQuery(item, synced: false)
    query[kSecReturnData] = true
    query[kSecMatchLimit] = kSecMatchLimitOne
    var data: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &data)
    if status == errSecItemNotFound {
      return nil
    }
    guard status == errSecSuccess else {
      throw KeychainError(status: status)
    }
    guard let data = data as? Data else {
      return nil
    }
    return String(data: data, encoding: .utf8)
  }

  /// Stores [value] as [item], replacing any value it had. A synced item
  /// can't be this-device-only, so it is readable while the device is
  /// unlocked on any of the user's devices.
  private static func write(_ value: String, as item: String, synced: Bool) throws {
    let query = baseQuery(item, synced: synced)
    let attributes: [CFString: Any] = [
      kSecValueData: Data(value.utf8),
      kSecAttrAccessible: synced
        ? kSecAttrAccessibleWhenUnlocked
        : kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
    ]
    var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
    if status == errSecItemNotFound {
      let item = query.merging(attributes) { _, new in new }
      status = SecItemAdd(item as CFDictionary, nil)
    }
    guard status == errSecSuccess else {
      throw KeychainError(status: status)
    }
  }

  /// Deletes [item]; deleting one that isn't there succeeds.
  private static func delete(_ item: String, synced: Bool) throws {
    let status = SecItemDelete(baseQuery(item, synced: synced) as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw KeychainError(status: status)
    }
  }

  /// Every synced item this device can see, by name. Values that aren't
  /// UTF-8 text are no keys, so they are left out.
  private static func readSynced() throws -> [String: String] {
    var query = baseQuery(nil, synced: true)
    query[kSecReturnAttributes] = true
    query[kSecReturnData] = true
    query[kSecMatchLimit] = kSecMatchLimitAll
    var found: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &found)
    if status == errSecItemNotFound {
      return [:]
    }
    guard status == errSecSuccess else {
      throw KeychainError(status: status)
    }
    var values: [String: String] = [:]
    for attributes in found as? [[CFString: Any]] ?? [] {
      guard
        let item = attributes[kSecAttrAccount] as? String,
        let data = attributes[kSecValueData] as? Data,
        let value = String(data: data, encoding: .utf8)
      else {
        continue
      }
      values[item] = value
    }
    return values
  }

  private static func badArguments(_ method: String) -> FlutterError {
    FlutterError(code: "bad-arguments", message: "Invalid arguments for \(method).", details: nil)
  }
}

/// A Keychain call that failed, with the Security framework's status.
private struct KeychainError: Error {
  let status: OSStatus

  var message: String {
    SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error \(status)."
  }
}
