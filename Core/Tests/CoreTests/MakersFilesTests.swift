import CryptoKit
import Foundation
import Testing
import os

@testable import Core

// note: slow and off by default; run it after a recipe's rules change:
// MAKERS_FILES=1 scripts/test --filter MakersFilesTests
@Suite struct MakersFilesTests {
  static let builds = URL(filePath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: ".work/builds")
  let scratch = FileManager.default.temporaryDirectory
    .appending(path: "core tests \(UUID().uuidString)")

  func contents(of folder: URL) throws -> [String: String] {
    let files = FileManager.default
    var found: [String: String] = [:]
    for case let path as String in try #require(files.enumerator(atPath: folder.path))
    where !["BUILD-INFO.json", ".build"].contains(path) {
      let file = folder.appending(path: path)
      let attributes = try files.attributesOfItem(atPath: file.path)
      let kind = attributes[.type] as? FileAttributeType
      if kind == .typeSymbolicLink {
        found[path] = "link to " + (try files.destinationOfSymbolicLink(atPath: file.path))
      } else if kind == .typeRegular {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        let isRunnable = (attributes[.posixPermissions] as? Int ?? 0) & 0o100 != 0
        found[path] =
          "\(isRunnable ? "program" : "file") "
          + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
      } else {
        found[path] = "folder"
      }
    }
    return found
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["MAKERS_FILES"] != nil))
  func aProgramFromItsMakersFilesIsTheOneWePacked() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    let files = FileManager.default
    let downloads = Self.builds.appending(path: "dl")
    var bySize: [Int: [URL]] = [:]
    for name in try files.contentsOfDirectory(atPath: downloads.path) {
      let file = downloads.appending(path: name)
      let size = try files.attributesOfItem(atPath: file.path)[.size] as? Int ?? 0
      bySize[size, default: []].append(file)
    }
    let wanted = ProcessInfo.processInfo.environment["MAKERS_FILES"] ?? ""
    let list = Catalog(folder: Self.builds.appending(path: "out"))
    var checked: [String] = []
    for entry in list.entries() where entry.parts != nil && (wanted == "1" || wanted == entry.name)
    {
      var fromMakers = entry
      fromMakers.file = nil
      fromMakers.parts = try entry.parts?.map { part in
        guard let sha256 = part.sha256 else { return part }
        var local = part
        local.url = try #require(
          bySize[part.size ?? 0]?.first { file in
            (try? Data(contentsOf: file, options: .mappedIfSafe)).map {
              SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined()
            } == sha256
          }, "no download for \(part.url ?? "") of \(entry.id)"
        ).absoluteString
        return local
      }
      let made = try await Catalog(folder: scratch).install(
        fromMakers, into: Locations(root: scratch.appending(path: "from makers")))
      let packed = try await list.install(
        entry, into: Locations(root: scratch.appending(path: "packed")))
      let (ours, theirs) = (try contents(of: packed.directory), try contents(of: made.directory))
      let differing = Set(ours.keys).union(theirs.keys).filter { ours[$0] != theirs[$0] }.sorted()
      #expect(
        differing.isEmpty,
        "\(entry.id): \(differing.count) differ, such as \(differing.prefix(6)): packed \(differing.prefix(3).map { ours[$0] ?? "nothing" }), from makers \(differing.prefix(3).map { theirs[$0] ?? "nothing" })"
      )
      try files.removeItem(at: packed.directory)
      try files.removeItem(at: made.directory)
      checked.append(entry.id)
    }
    #expect(!checked.isEmpty)
    print("makers' files checked:", checked.joined(separator: ", "))
  }

  // note: a real download from the maker, off by default:
  // MAKERS_DOWNLOAD=node scripts/test --filter MakersFilesTests
  @Test(.enabled(if: ProcessInfo.processInfo.environment["MAKERS_DOWNLOAD"] != nil))
  func aProgramIsDownloadedFromItsMakerAndItsProgressIsTold() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    let wanted = ProcessInfo.processInfo.environment["MAKERS_DOWNLOAD"] ?? ""
    let list = Catalog(folder: Self.builds.appending(path: "out"))
    var entry = try #require(list.entries().last { $0.name == wanted && $0.parts != nil })
    entry.file = nil
    let heard = OSAllocatedUnfairLock(initialState: [[Int64]]())
    let made = try await Catalog(folder: scratch).install(
      entry, into: Locations(root: scratch.appending(path: "from makers"))
    ) { received, whole in heard.withLock { $0.append([received, whole]) } }
    let packed = try await list.install(
      list.entries().last { $0.id == entry.id } ?? entry,
      into: Locations(root: scratch.appending(path: "packed")))
    #expect(try contents(of: packed.directory) == contents(of: made.directory))
    let told = heard.withLock { $0 }
    let whole = Int64(
      Dictionary(
        (entry.parts ?? []).compactMap { part in part.url.map { ($0, part.size ?? 0) } },
        uniquingKeysWith: { first, _ in first }
      ).values.reduce(0, +))
    #expect(told.count > 2 && told.allSatisfy { $0[1] == whole && $0[0] <= whole })
    #expect(told.map { $0[0] } == told.map { $0[0] }.sorted() && told.last?[0] == whole)
    print("downloaded \(entry.id): told \(told.count) times, last \(told.last ?? [])")
  }
}
