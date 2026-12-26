import Foundation
import dnssd

public struct AnnounceFailure: LocalizedError, Equatable {
  public let name: String
  public let code: Int32

  public var errorDescription: String? {
    localized("\(name) could not be announced (\(String(code)))")
  }
}

public enum Announcement: Equatable, Sendable {
  case waiting
  case announced
  case refused(Int32)
}

private final class Answer: Sendable {
  let name: String
  let report: AsyncStream<(name: String, state: Announcement)>.Continuation

  init(_ name: String, _ report: AsyncStream<(name: String, state: Announcement)>.Continuation) {
    self.name = name
    self.report = report
  }
}

// note: a name is announced to this Mac only, or, for a shared site, on the network with the
// Mac's own network address. This Mac alone also hears ::1 for a shared name: a lookup for both
// families fails now and then when one of them has no answer, and an IPv6 address of the network
// would reach a project with a zone (fe80::1%en0), which nothing reads as an address. macOS
// answers a registration made by an app only after the user allows the app under Local Network;
// until then the name stays `waiting`. One answer is enough to call a name announced: the
// second record's answer does not always arrive.
public actor NameAnnouncer {
  public nonisolated let changes: AsyncStream<(name: String, state: Announcement)>
  private nonisolated let report: AsyncStream<(name: String, state: Announcement)>.Continuation
  private var connection: DNSServiceRef?
  private var records:
    [String: (address: [UInt8]?, made: [(record: DNSRecordRef, answer: Answer)])] = [:]

  public init() {
    (changes, report) = AsyncStream.makeStream()
  }

  isolated deinit {
    if let connection { DNSServiceRefDeallocate(connection) }
  }

  public var names: Set<String> { Set(records.keys) }

  // note: a device keeps an address this long, as it keeps the Mac's own name (macOS's default
  // for other records is 75 minutes, which outlasts a change of the Mac's connection).
  private let secondsKept: UInt32 = 120

  public func announce(_ name: String, at network: [UInt8]? = nil) throws {
    if let published = records[name] {
      if published.address == network { return }
      withdraw(name)
    }
    let connection = try open(for: name)
    let here = UInt32(kDNSServiceInterfaceIndexLocalOnly)
    let wanted: [(Int, [UInt8], UInt32)] =
      [
        network.map { (kDNSServiceType_A, $0, UInt32(kDNSServiceInterfaceIndexAny)) }
          ?? (kDNSServiceType_A, [127, 0, 0, 1], here),
        (kDNSServiceType_AAAA, [UInt8](repeating: 0, count: 15) + [1], here),
      ]
    report.yield((name, .waiting))
    var made: [(record: DNSRecordRef, answer: Answer)] = []
    for (type, address, interface) in wanted {
      var record: DNSRecordRef?
      let answer = Answer(name, report)
      let code = DNSServiceRegisterRecord(
        connection, &record, DNSServiceFlags(kDNSServiceFlagsUnique),
        interface, name, UInt16(type),
        UInt16(kDNSServiceClass_IN), UInt16(address.count), address, secondsKept,
        { _, _, _, code, context in
          guard let context else { return }
          let answer = Unmanaged<Answer>.fromOpaque(context).takeUnretainedValue()
          let fine = code == kDNSServiceErr_NoError
          answer.report.yield((answer.name, fine ? .announced : .refused(code)))
        }, Unmanaged.passUnretained(answer).toOpaque())
      guard code == kDNSServiceErr_NoError, let record else {
        for (record, _) in made { DNSServiceRemoveRecord(connection, record, 0) }
        throw AnnounceFailure(name: name, code: code)
      }
      made.append((record, answer))
    }
    records[name] = (network, made)
  }

  public func withdraw(_ name: String) {
    guard let connection, let made = records.removeValue(forKey: name)?.made else { return }
    for (record, _) in made { DNSServiceRemoveRecord(connection, record, 0) }
  }

  private func open(for name: String) throws -> DNSServiceRef {
    if let connection { return connection }
    var opened: DNSServiceRef?
    let code = DNSServiceCreateConnection(&opened)
    guard code == kDNSServiceErr_NoError, let opened else {
      throw AnnounceFailure(name: name, code: code)
    }
    DNSServiceSetDispatchQueue(opened, DispatchQueue(label: "name-announcer"))
    connection = opened
    return opened
  }
}
