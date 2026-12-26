import Foundation
import Synchronization
import Testing

@testable import Core

@Suite struct NameAnnouncerTests {
  @Test func theConnectionTheMacPrefersIsSharedOn() {
    let cable: (interface: String, address: [UInt8]) = ("en7", [192, 168, 50, 141])
    let wifi: (interface: String, address: [UInt8]) = ("en0", [192, 168, 50, 220])
    let order = { LocalNetwork.mainFirst([wifi, cable], main: $0).map(\.interface) }
    #expect(order("en7") == ["en7", "en0"])
    #expect(order("utun4") == ["en0", "en7"])
    #expect(order(nil) == ["en0", "en7"])
    if let main = LocalNetwork.mainInterface, main.hasPrefix("en") {
      #expect(LocalNetwork.addresses().first?.interface == main)
    }
  }

  @Test func anAnnouncedNameAnswersOnThisMacInBothAddressFamilies() async throws {
    let name = "core-test-\(UUID().uuidString.prefix(8).lowercased()).local"
    let announcer = NameAnnouncer()
    try await announcer.announce(name)
    try await announcer.announce(name)
    #expect(await announcer.names == [name])
    let seen = Mutex<[Announcement]>([])
    let listener = Task {
      for await change in announcer.changes where change.name == name {
        seen.withLock { $0.append(change.state) }
      }
    }
    for _ in 0..<60 where seen.withLock(\.count) < 2 {
      try await Task.sleep(for: .milliseconds(50))
    }
    listener.cancel()
    let states = seen.withLock { $0 }
    #expect(states.prefix(2) == [.waiting, .announced])
    for _ in 0..<20 where addresses(of: name).count < 2 {
      try await Task.sleep(for: .milliseconds(50))
    }
    #expect(addresses(of: name) == ["127.0.0.1", "::1"])
    await announcer.withdraw(name)
    #expect(await announcer.names.isEmpty)
  }

  @Test func aSharedNameHasNoAddressWithAZone() async throws {
    let network = try #require(LocalNetwork.address())
    let name = "core-test-\(UUID().uuidString.prefix(8).lowercased()).local"
    let announcer = NameAnnouncer()
    try await announcer.announce(name, at: network)
    for _ in 0..<60 where addresses(of: name).count < 2 {
      try await Task.sleep(for: .milliseconds(50))
    }
    #expect(addresses(of: name) == [network.map(String.init).joined(separator: "."), "::1"])
    await announcer.withdraw(name)
  }

  func addresses(of name: String) -> Set<String> {
    var hints = addrinfo()
    hints.ai_socktype = SOCK_STREAM
    var first: UnsafeMutablePointer<addrinfo>?
    guard getaddrinfo(name, nil, &hints, &first) == 0 else { return [] }
    defer { freeaddrinfo(first) }
    var found: Set<String> = []
    var next = first
    while let entry = next {
      var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
      getnameinfo(
        entry.pointee.ai_addr, entry.pointee.ai_addrlen, &host, socklen_t(host.count), nil, 0,
        NI_NUMERICHOST)
      found.insert(String(cString: host))
      next = entry.pointee.ai_next
    }
    return found
  }
}
