import Foundation
import Testing

@testable import Core

@Suite struct LocationsTests {
  @Test func aDataFolderIsClaimedOnce() {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "c k \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: root) }
    #expect(Locations(root: root).claim())
    #expect(!Locations(root: root).claim())
    #expect(Locations(root: root.appending(path: "another")).claim())
  }
}
