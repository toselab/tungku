import Foundation
import SystemConfiguration

public enum LocalNetwork {
  // note: the connection macOS itself prefers (the default route's) wins unless Settings names
  // an interface; a Mac on two networks shares on one of them.
  public static func address(on interface: String? = nil) -> [UInt8]? {
    let all = addresses()
    return (all.first { $0.interface == interface } ?? all.first)?.address
  }

  public static func addresses() -> [(interface: String, address: [UInt8])] {
    var first: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&first) == 0 else { return [] }
    defer { freeifaddrs(first) }
    let up = UInt32(IFF_UP | IFF_RUNNING)
    var next = first
    var found: [(interface: String, address: [UInt8])] = []
    while let entry = next?.pointee {
      next = entry.ifa_next
      let name = String(cString: entry.ifa_name)
      guard let raw = entry.ifa_addr, raw.pointee.sa_family == UInt8(AF_INET),
        name.hasPrefix("en"), entry.ifa_flags & up == up
      else { continue }
      let bytes = raw.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
        withUnsafeBytes(of: $0.pointee.sin_addr) { Array($0) }
      }
      if isLocal(bytes) { found.append((name, bytes)) }
    }
    return mainFirst(found, main: mainInterface)
  }

  static var mainInterface: String? {
    let global = SCDynamicStoreCopyValue(nil, "State:/Network/Global/IPv4" as CFString)
    return (global as? [String: Any])?["PrimaryInterface"] as? String
  }

  static func mainFirst(
    _ found: [(interface: String, address: [UInt8])], main: String?
  ) -> [(interface: String, address: [UInt8])] {
    found.filter { $0.interface == main } + found.filter { $0.interface != main }
  }

  static func isLocal(_ address: [UInt8]) -> Bool {
    switch (address[0], address[1]) {
    case (10, _), (192, 168), (169, 254), (172, 16...31): true
    default: false
    }
  }
}
