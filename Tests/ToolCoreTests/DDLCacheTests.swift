import XCTest
@testable import ToolCore

final class DDLCacheTests: XCTestCase {
  func testExpiryDoesNotExtendOnReadAndAccountsForUnicodeBytes() {
    var cache = DDLCache(maxEntries: 2, maxBytes: 20, lifetime: 10)
    cache.insert("你好", for: "a", now: 0)
    XCTAssertEqual(cache.bytes, 7)
    XCTAssertEqual(cache.value(for: "a", now: 9), "你好")
    XCTAssertNil(cache.value(for: "a", now: 10))
    XCTAssertEqual(cache.bytes, 0)
    cache.insert("x", for: "a", now: 20)
    XCTAssertNil(cache.value(for: "a", now: 19), "Clock reversal never reuses old metadata")
  }
  func testLRUByteLimitAndExplicitInvalidation() {
    var cache = DDLCache(maxEntries: 2, maxBytes: 12)
    cache.insert("111", for: "a", now: 0)
    cache.insert("222", for: "b", now: 0)
    XCTAssertNotNil(cache.value(for: "a", now: 1))
    cache.insert("333", for: "c", now: 2)
    XCTAssertNil(cache.value(for: "b", now: 2))
    cache.insert("12345678", for: "d", now: 2)
    XCTAssertLessThanOrEqual(cache.bytes, 12)
    XCTAssertEqual(cache.count, 1)
    cache.remove("d")
    XCTAssertEqual(cache.bytes, 0)
    cache.insert("x", for: "a", now: 3)
    cache.removeAll()
    XCTAssertNil(cache.value(for: "a", now: 3))
    cache.insert(String(repeating: "x", count: 100), for: "huge", now: 4)
    XCTAssertEqual(cache.count, 0)
  }
  func testStaleSnapshotIsAvailableButNeverMarkedFreshOrExtended() {
    var cache = DDLCache(maxEntries: 2, maxBytes: 20, lifetime: 10)
    cache.insert("old", for: "table", now: 0)
    XCTAssertEqual(cache.snapshot(for: "table", now: 9)?.isFresh, true)
    XCTAssertEqual(cache.snapshot(for: "table", now: 10)?.isFresh, false)
    XCTAssertEqual(cache.snapshot(for: "table", now: 15)?.text, "old")
    XCTAssertLessThanOrEqual(cache.bytes, 20)
    XCTAssertNil(cache.snapshot(for: "table", now: -1))
  }
  func testIndependentConnectionCachesCannotShareDefinition() {
    var first = DDLCache(), second = DDLCache()
    first.insert("CREATE TABLE one", for: "same-schema-and-table", now: 1)
    XCTAssertNil(second.value(for: "same-schema-and-table", now: 2))
  }
}
