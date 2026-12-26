import CryptoKit
import Foundation
import Testing
import os

@testable import Core

@Suite struct CatalogTests {
  let scratch = FileManager.default.temporaryDirectory
    .appending(path: "core tests \(UUID().uuidString)")

  func makeCatalog(folderInArchive: String = "demo-1.2.3") throws -> (Catalog, CatalogEntry) {
    let list = scratch.appending(path: "list")
    let source = scratch.appending(path: "source/\(folderInArchive)/bin")
    try FileManager.default.createDirectory(at: list, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
    try "#!/bin/sh\necho demo\n".write(
      to: source.appending(path: "demo"), atomically: true, encoding: .utf8)
    let archive = list.appending(path: "demo-1.2.3-arm64.tar.gz")
    let tar = Process()
    tar.executableURL = URL(filePath: "/usr/bin/tar")
    tar.arguments = [
      "-czf", archive.path, "-C", scratch.appending(path: "source").path, folderInArchive,
    ]
    try tar.run()
    tar.waitUntilExit()
    let data = try Data(contentsOf: archive)
    let entry = CatalogEntry(
      name: "demo", version: "1.2.3", build: 3, file: archive.lastPathComponent,
      size: data.count, sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
      minimumMacOS: "26.0", architecture: "arm64", licence: "MIT")
    try JSONEncoder().encode(entry).write(to: list.appending(path: "demo-1.2.3.json"))
    try "not a list entry".write(
      to: list.appending(path: "broken.json"), atomically: true, encoding: .utf8)
    return (Catalog(folder: list), entry)
  }

  @Test func installsWhatTheListNames() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    let (catalog, entry) = try makeCatalog()
    #expect(catalog.entries() == [entry])
    let locations = Locations(root: scratch.appending(path: "data root"))
    let program = try await catalog.install(entry, into: locations)
    #expect(locations.installed("demo") == program)
    #expect(program.build == 3)
    #expect(FileManager.default.fileExists(atPath: program.directory.path + "/bin/demo"))
    #expect(try await catalog.install(entry, into: locations) == program)
    #expect(try FileManager.default.contentsOfDirectory(atPath: locations.programs.path).count == 1)
  }

  @Test func refusesAnArchiveThatDoesNotMatchTheList() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    let (catalog, entry) = try makeCatalog()
    let locations = Locations(root: scratch.appending(path: "data root"))
    let archive = catalog.folder.appending(path: "demo-1.2.3-arm64.tar.gz")
    var data = try Data(contentsOf: archive)
    data[data.count / 2] ^= 0xFF
    try data.write(to: archive)
    await #expect(throws: CatalogError.wrongChecksum(archive.lastPathComponent)) {
      try await catalog.install(entry, into: locations)
    }
    try data.dropLast().write(to: archive)
    await #expect(throws: CatalogError.wrongSize(archive.lastPathComponent)) {
      try await catalog.install(entry, into: locations)
    }
    #expect(locations.installed("demo") == nil)
  }

  @Test func refusesAnArchiveWithAnotherFolderInside() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    let (catalog, entry) = try makeCatalog(folderInArchive: "other-9.9.9")
    let locations = Locations(root: scratch.appending(path: "data root"))
    await #expect(throws: CatalogError.unexpectedContents("demo-1.2.3-arm64.tar.gz")) {
      try await catalog.install(entry, into: locations)
    }
    #expect(locations.installed("demo") == nil)
    #expect(locations.installed("other") == nil)
  }

  func part(_ file: URL, _ change: (inout CatalogPart) -> Void = { _ in }) throws -> CatalogPart {
    let data = try Data(contentsOf: file)
    var part = CatalogPart(
      url: file.absoluteString, size: data.count,
      sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
    change(&part)
    return part
  }

  func makersFiles() throws -> (zip: URL, binary: URL) {
    let folder = scratch.appending(path: "maker/tool-darwin/extras")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for name in ["tool_arm64", "LICENSE", "extras/notes.txt", "extras/secret.dylib"] {
      try "#!/bin/sh\necho \(name)\n".write(
        to: folder.deletingLastPathComponent().appending(path: name), atomically: true,
        encoding: .utf8)
    }
    let zip = scratch.appending(path: "maker/tool.zip")
    let tar = Process()
    tar.executableURL = URL(filePath: "/usr/bin/zip")
    tar.currentDirectoryURL = scratch.appending(path: "maker")
    tar.arguments = ["-qr", zip.path, "tool-darwin"]
    try tar.run()
    tar.waitUntilExit()
    let binary = scratch.appending(path: "maker/single")
    try "#!/bin/sh\necho single\n".write(to: binary, atomically: true, encoding: .utf8)
    return (zip, binary)
  }

  func entry(_ parts: [CatalogPart]) -> CatalogEntry {
    CatalogEntry(
      name: "tool", version: "2.0", build: 1, size: 0, minimumMacOS: "26.0",
      architecture: "arm64", licence: "MIT", parts: parts)
  }

  @Test func installsAProgramFromItsMakersFiles() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    let (zip, binary) = try makersFiles()
    var entry = entry([
      try part(zip) { ($0.strip, $0.into, $0.only) = (1, "bin", ["*/tool_arm64"]) },
      try part(zip) {
        ($0.strip, $0.into, $0.only, $0.without) = (1, "share", ["*/extras"], ["*.dylib"])
      },
      try part(binary) { ($0.into, $0.name, $0.executable) = ("bin", "single", true) },
      CatalogPart(text: "<?php\n", into: "etc", name: "settings.php"),
    ])
    entry.moves = ["bin/tool_arm64": "bin/tool"]
    entry.links = ["bin/toolx": "tool"]
    let locations = Locations(root: scratch.appending(path: "data root"))
    let heard = OSAllocatedUnfairLock(initialState: [[Int64]]())
    let program = try await Catalog(folder: scratch).install(entry, into: locations) {
      received, whole in heard.withLock { $0.append([received, whole]) }
    }
    let files = FileManager.default
    let sizes = try [zip, binary].map {
      try #require(try files.attributesOfItem(atPath: $0.path)[.size] as? Int64)
    }
    let told = heard.withLock { $0 }
    #expect(!told.isEmpty)
    #expect(told.allSatisfy { $0[1] == sizes[0] + sizes[1] && $0[0] <= $0[1] })
    #expect(told.map { $0[0] } == told.map { $0[0] }.sorted())
    let found = try #require(files.enumerator(atPath: program.directory.path))
      .compactMap { $0 as? String }.sorted()
    #expect(
      found == [
        ".build", "bin", "bin/single", "bin/tool", "bin/toolx", "etc", "etc/settings.php", "share",
        "share/extras", "share/extras/notes.txt",
      ])
    #expect(files.isExecutableFile(atPath: program.directory.path + "/bin/single"))
    #expect(
      try files.destinationOfSymbolicLink(atPath: program.directory.path + "/bin/toolx") == "tool")
    #expect(try files.contentsOfDirectory(atPath: locations.programs.path) == ["tool-2.0"])
  }

  @Test func aCancelledInstallLeavesNothing() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    let (zip, binary) = try makersFiles()
    let entry = entry([
      try part(zip) { $0.into = "bin" },
      try part(binary) { ($0.into, $0.name) = ("bin", "single") },
    ])
    let locations = Locations(root: scratch.appending(path: "data root"))
    let catalog = Catalog(folder: scratch)
    let work = Task {
      while !Task.isCancelled { await Task.yield() }
      _ = try await catalog.install(entry, into: locations)
    }
    work.cancel()
    await #expect(throws: URLError(.cancelled)) { try await work.value }
    #expect(locations.installed("tool") == nil)
    let left = try? FileManager.default.contentsOfDirectory(atPath: locations.programs.path)
    #expect(left ?? [] == [])
  }

  @Test func installsNothingWhenAMakersFileChanged() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    let (zip, binary) = try makersFiles()
    let entry = entry([
      try part(zip) { $0.into = "bin" },
      try part(binary) { ($0.into, $0.name) = ("bin", "single") },
    ])
    try "#!/bin/sh\necho simple\n".write(to: binary, atomically: true, encoding: .utf8)
    let locations = Locations(root: scratch.appending(path: "data root"))
    await #expect(throws: CatalogError.wrongChecksum("single")) {
      try await Catalog(folder: scratch).install(entry, into: locations)
    }
    try FileManager.default.removeItem(at: zip)
    await #expect(throws: URLError.self) {
      try await Catalog(folder: scratch).install(entry, into: locations)
    }
    #expect(locations.installed("tool") == nil)
    #expect(try FileManager.default.contentsOfDirectory(atPath: locations.programs.path) == [])
  }

  @Test func refusesAPlaceOutsideTheProgramsFolder() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    let (_, binary) = try makersFiles()
    let locations = Locations(root: scratch.appending(path: "data root"))
    for change: (inout CatalogPart) -> Void in [
      { $0.into = "../outside" }, { $0.name = "/tmp/outside" }, { $0.name = "a/../../outside" },
    ] {
      let entry = entry([
        try part(binary) {
          $0.name = "single"
          change(&$0)
        }
      ])
      await #expect(throws: CatalogError.self) {
        try await Catalog(folder: scratch).install(entry, into: locations)
      }
    }
    var linked = entry([try part(binary) { $0.name = "single" }])
    linked.links = ["shell": "/bin/sh"]
    await #expect(throws: CatalogError.self) {
      try await Catalog(folder: scratch).install(linked, into: locations)
    }
    #expect(locations.installed("tool") == nil)
  }

  @Test func keepsTheHostedListAndReadsIt() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    let (_, binary) = try makersFiles()
    let hosted = scratch.appending(path: "hosted.json")
    let listed = [entry([try part(binary) { $0.name = "single" }])]
    try JSONEncoder().encode(listed).write(to: hosted)
    let catalog = Catalog(folder: scratch.appending(path: "kept list"))
    let secret = Curve25519.Signing.PrivateKey()
    let key = secret.publicKey.rawRepresentation.base64EncodedString()
    let sign = {
      try (secret.signature(for: Data(contentsOf: hosted)).base64EncodedString() + "\n")
        .write(to: hosted.appendingPathExtension("sig"), atomically: true, encoding: .utf8)
    }
    await #expect(throws: CatalogError.notSigned("hosted.json")) {
      try await catalog.refresh(from: hosted, signedBy: key)
    }
    try sign()
    try await catalog.refresh(from: hosted, signedBy: key)
    #expect(catalog.entries() == listed)
    let changed = [entry([try part(binary) { $0.name = "other" }])]
    try JSONEncoder().encode(changed).write(to: hosted)
    await #expect(throws: CatalogError.notSigned("hosted.json")) {
      try await catalog.refresh(from: hosted, signedBy: key)
    }
    try sign()
    let other = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString()
    for wrong in [other, "", "not a key"] {
      await #expect(throws: CatalogError.notSigned("hosted.json")) {
        try await catalog.refresh(from: hosted, signedBy: wrong)
      }
    }
    #expect(catalog.entries() == listed)
    try "<html>not found</html>".write(to: hosted, atomically: true, encoding: .utf8)
    await #expect(throws: CatalogError.changedOrMoved("hosted.json")) {
      try await catalog.refresh(from: hosted, signedBy: key)
    }
    #expect(catalog.entries() == listed)
  }

  static let releaseSigner = URL(filePath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(
      path: ".work/build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update")

  @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: releaseSigner.path)))
  func aSignatureFromTheReleasesOwnToolIsAccepted() throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    let secret = Curve25519.Signing.PrivateKey()
    let keyFile = scratch.appending(path: "key")
    let list = scratch.appending(path: "programs.json")
    try secret.rawRepresentation.base64EncodedString()
      .write(to: keyFile, atomically: true, encoding: .utf8)
    try Data("[]".utf8).write(to: list)
    let signature = try Tool.run(
      Self.releaseSigner.path, ["-p", "--ed-key-file", keyFile.path, list.path])
    let key = secret.publicKey.rawRepresentation.base64EncodedString()
    #expect(Catalog.isSigned(Data("[]".utf8), by: signature, key: key))
    #expect(!Catalog.isSigned(Data("[ ]".utf8), by: signature, key: key))
  }
}
