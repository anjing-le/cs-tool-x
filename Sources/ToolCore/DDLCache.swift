import Foundation

/// Owned by one connected workspace: never shared across accounts/databases or persisted.
public struct DDLCache {
  private struct Entry { let text: String; let created: TimeInterval; var access: UInt64 }
  private var entries: [String: Entry] = [:]
  private var serial: UInt64 = 0
  public private(set) var bytes = 0
  public var count: Int { entries.count }
  private let maxEntries: Int
  private let maxBytes: Int
  private let lifetime: TimeInterval
  public init(maxEntries: Int = 16, maxBytes: Int = 1024 * 1024, lifetime: TimeInterval = 300) {
    self.maxEntries = max(1, maxEntries)
    self.maxBytes = max(1, maxBytes)
    self.lifetime = max(0, lifetime)
  }
  /// Retain bounded old text for immediate stale display while revalidating.
  public mutating func snapshot(for key: String, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> (text: String, isFresh: Bool)? {
    guard var entry = entries[key] else { return nil }
    guard now >= entry.created else { remove(key); return nil }
    serial += 1; entry.access = serial; entries[key] = entry
    return (entry.text, now - entry.created < lifetime)
  }
  public mutating func value(for key: String, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> String? {
    guard var entry = entries[key] else { return nil }
    guard now >= entry.created, now - entry.created < lifetime else {
      remove(key); return nil
    }
    serial += 1; entry.access = serial; entries[key] = entry
    return entry.text
  }
  public mutating func insert(_ text: String, for key: String, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
    remove(key)
    let size = text.utf8.count + key.utf8.count
    guard size <= maxBytes else { return }
    while entries.count >= maxEntries || bytes + size > maxBytes {
      guard let oldest = entries.min(by: { $0.value.access < $1.value.access })?.key else { break }
      remove(oldest)
    }
    serial += 1; entries[key] = Entry(text: text, created: now, access: serial); bytes += size
  }
  public mutating func remove(_ key: String) {
    if let entry = entries.removeValue(forKey: key) { bytes -= entry.text.utf8.count + key.utf8.count }
  }
  public mutating func removeAll() { entries.removeAll(); bytes = 0 }
}
