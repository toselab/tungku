import CryptoKit
import Foundation
import Synchronization

// note: one download of a program. An archive is unpacked into `into`, without its first `strip`
// folders, taking `only` and leaving out `without`; with `name` the download is kept as that one
// file. `text` is a small file the list carries itself. An address without a scheme is a file
// beside the list.
public struct CatalogPart: Codable, Equatable, Sendable {
  public var url: String?
  public var text: String?
  public var size: Int?
  public var sha256: String?
  public var strip: Int?
  public var into: String?
  public var name: String?
  public var executable: Bool?
  public var only: [String]?
  public var without: [String]?
}

public struct CatalogEntry: Codable, Equatable, Identifiable, Sendable {
  public let name: String
  public let version: String
  public let build: Int
  public var file: String?
  public let size: Int
  public var sha256: String?
  public let minimumMacOS: String
  public let architecture: String
  public let licence: String
  public var extensions: [String: String]?
  public var parts: [CatalogPart]?
  public var moves: [String: String]?
  public var links: [String: String]?

  public var id: String { "\(name)-\(version)" }
}

public enum CatalogError: LocalizedError, Equatable {
  case wrongSize(String)
  case wrongChecksum(String)
  case unexpectedContents(String)
  case changedOrMoved(String)
  case notSigned(String)

  public var errorDescription: String? {
    switch self {
    case .wrongSize(let file): localized("\(file) does not have the size the list names")
    case .wrongChecksum(let file):
      localized("\(file) does not match the checksum the list names")
    case .unexpectedContents(let file): localized("\(file) does not hold what the list names")
    case .changedOrMoved(let place):
      localized("The file at \(place) has changed or moved. Nothing was installed.")
    case .notSigned(let place):
      localized(
        "The list of programs at \(place) is not signed with the updates' key. It was not used.")
    }
  }
}

// note: reads the list from a folder on this Mac: the folder the recipes write (development), or
// the copy `refresh` keeps of the hosted list. The hosted list is kept only when the file
// beside it, `<list>.sig`, is its Ed25519 signature by the updates' key (Sparkle's
// `sign_update -p`); its downloads are checked against the checksums it names.
public struct Catalog: Sendable {
  public let folder: URL

  public init(folder: URL) {
    self.folder = folder
  }

  public func entries() -> [CatalogEntry] {
    let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    return
      files
      .filter { $0.hasSuffix(".json") }
      .compactMap { try? Data(contentsOf: folder.appending(path: $0)) }
      .flatMap { data in
        (try? JSONDecoder().decode([CatalogEntry].self, from: data))
          ?? (try? JSONDecoder().decode(CatalogEntry.self, from: data)).map { [$0] } ?? []
      }
      .sorted { $0.id.compare($1.id, options: .numeric) == .orderedAscending }
  }

  public func refresh(from address: URL, signedBy key: String) async throws {
    let place = address.host() ?? address.lastPathComponent
    let (data, response) = try await URLSession.shared.data(from: address)
    guard (response as? HTTPURLResponse).map({ $0.statusCode == 200 }) ?? true,
      (try? JSONDecoder().decode([CatalogEntry].self, from: data)) != nil
    else { throw CatalogError.changedOrMoved(place) }
    let beside = address.appendingPathExtension(Self.signatureSuffix)
    guard let (signature, _) = try? await URLSession.shared.data(from: beside),
      Self.isSigned(data, by: String(decoding: signature, as: UTF8.self), key: key)
    else { throw CatalogError.notSigned(place) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try data.write(to: folder.appending(path: Self.hostedList), options: .atomic)
  }

  public static let signatureSuffix = "sig"

  public static func isSigned(_ data: Data, by signature: String, key: String) -> Bool {
    guard let key = Data(base64Encoded: key),
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: key),
      let signature = Data(
        base64Encoded: signature.trimmingCharacters(in: .whitespacesAndNewlines))
    else { return false }
    return key.isValidSignature(signature, for: data)
  }

  public static let hostedList = "programs.json"

  // note: `told` hears how many bytes of the downloads have arrived and how many the list
  // names in all; an archive beside the list is not downloaded and is not told.
  @discardableResult
  public func install(
    _ entry: CatalogEntry, into locations: Locations,
    told: @escaping @Sendable (_ received: Int64, _ of: Int64) -> Void = { _, _ in }
  ) async throws -> InstalledProgram {
    let files = FileManager.default
    let incoming = locations.programs.appending(path: ".incoming-\(UUID().uuidString)")
    let made = incoming.appending(path: entry.id)
    try files.createDirectory(at: made, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: incoming) }
    var fetched: [String: URL] = [:]
    let parts = parts(of: entry)
    let sizes = Dictionary(
      parts.compactMap { part in
        part.url.flatMap { Self.remote($0) == nil ? nil : ($0, Int64(part.size ?? 0)) }
      }, uniquingKeysWith: { first, _ in first })
    let whole = sizes.values.reduce(0, +)
    var before: Int64 = 0
    for (number, part) in parts.enumerated() {
      if Task.isCancelled { throw URLError(.cancelled) }
      let folder = try Self.place(part.into ?? "", in: made)
      try files.createDirectory(at: folder, withIntermediateDirectories: true)
      if let text = part.text, let name = part.name {
        try Data(text.utf8).write(to: Self.place(name, in: folder))
        continue
      }
      guard let address = part.url, let sha256 = part.sha256 else {
        throw CatalogError.unexpectedContents(entry.id)
      }
      let file: URL
      if let had = fetched[address] {
        file = had
      } else {
        let had = before
        file = try await fetch(address, to: incoming.appending(path: ".part-\(number)")) {
          told(had + $0, whole)
        }
        fetched[address] = file
        before += sizes[address] ?? 0
      }
      let label = URL(string: address)?.lastPathComponent ?? address
      let data = try Data(contentsOf: file, options: .mappedIfSafe)
      let checksum = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
      if data.count != part.size ?? data.count || checksum != sha256 {
        if let host = Self.remote(address)?.host() { throw CatalogError.changedOrMoved(host) }
        throw data.count != part.size ?? data.count
          ? CatalogError.wrongSize(label) : CatalogError.wrongChecksum(label)
      }
      if let name = part.name {
        let kept = try Self.place(name, in: folder)
        try files.copyItem(at: file, to: kept)
        if part.executable == true {
          try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: kept.path)
        }
      } else {
        do {
          try Tool.run(
            "/usr/bin/tar",
            ["-xf", file.path, "-C", folder.path, "--strip-components", "\(part.strip ?? 0)"]
              + (part.without ?? []).flatMap { ["--exclude", $0] } + (part.only ?? []))
        } catch is ToolFailure {
          throw CatalogError.unexpectedContents(label)
        }
      }
    }
    let isFromParts = parts == entry.parts
    for (from, to) in (isFromParts ? entry.moves : nil) ?? [:] {
      let moved = try Self.place(to, in: made)
      try files.createDirectory(
        at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
      try files.moveItem(at: Self.place(from, in: made), to: moved)
    }
    for (path, target) in (isFromParts ? entry.links : nil) ?? [:] {
      _ = try Self.place(target, in: made)
      try files.createSymbolicLink(
        atPath: Self.place(path, in: made).path, withDestinationPath: target)
    }
    guard try !files.contentsOfDirectory(atPath: made.path).isEmpty else {
      throw CatalogError.unexpectedContents(entry.file ?? entry.id)
    }
    let destination = locations.programs.appending(path: entry.id)
    if files.fileExists(atPath: destination.path) { try files.removeItem(at: destination) }
    try files.moveItem(at: made, to: destination)
    try Data("\(entry.build)\n".utf8).write(to: destination.appending(path: Locations.buildFile))
    return InstalledProgram(
      name: entry.name, version: entry.version, directory: destination, build: entry.build)
  }

  // note: an archive that sits beside the list is taken before the makers' addresses, so
  // development and the tests install without the network.
  private func parts(of entry: CatalogEntry) -> [CatalogPart] {
    let whole = CatalogPart(
      url: entry.file, size: entry.size, sha256: entry.sha256, strip: 1, only: [entry.id])
    let isBeside =
      entry.file.map { FileManager.default.fileExists(atPath: folder.appending(path: $0).path) }
      ?? false
    return isBeside ? [whole] : entry.parts ?? [whole]
  }

  private static func remote(_ address: String) -> URL? {
    address.hasPrefix("https://") || address.hasPrefix("file://") ? URL(string: address) : nil
  }

  private static func place(_ path: String, in folder: URL) throws -> URL {
    guard !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else {
      throw CatalogError.unexpectedContents(path)
    }
    return path.isEmpty ? folder : folder.appending(path: path)
  }

  private func fetch(
    _ address: String, to file: URL, told: @escaping @Sendable (Int64) -> Void
  ) async throws -> URL {
    guard let url = Self.remote(address) else { return try Self.place(address, in: folder) }
    let watch = Watch()
    let response: URLResponse = try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { going in
        let task = URLSession.shared.downloadTask(with: url) { downloaded, response, error in
          watch.seen = nil
          going.resume(
            with: Result {
              guard let downloaded, let response else { throw error ?? URLError(.unknown) }
              try FileManager.default.moveItem(at: downloaded, to: file)
              return response
            })
        }
        watch.seen = task.observe(\.countOfBytesReceived) { task, _ in
          let received = task.countOfBytesReceived
          guard received - watch.last >= 1 << 18 || received == task.countOfBytesExpectedToReceive
          else { return }
          watch.last = received
          told(received)
        }
        watch.download.withLock { $0 = task }
        task.resume()
        if Task.isCancelled { task.cancel() }
      }
    } onCancel: {
      watch.download.withLock { $0?.cancel() }
    }
    guard (response as? HTTPURLResponse).map({ $0.statusCode == 200 }) ?? true else {
      throw CatalogError.changedOrMoved(url.host() ?? address)
    }
    if let size = try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int64 {
      told(size)
    }
    return file
  }

  // note: told at the first byte and then every quarter of a megabyte; a small file may end
  // before its task is seen once, so the whole file is told again when it is in place.
  private final class Watch: @unchecked Sendable {
    var seen: NSKeyValueObservation?
    var last = Int64(-1 << 18)
    let download = Mutex<URLSessionDownloadTask?>(nil)
  }
}
