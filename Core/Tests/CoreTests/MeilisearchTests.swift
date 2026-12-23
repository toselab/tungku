import Foundation
import Testing

@testable import Core

@Suite struct MeilisearchTests {
  let root = FileManager.default.temporaryDirectory
    .appending(path: "c t \(UUID().uuidString.prefix(8))")
  let files = FileManager.default

  func write(_ version: String, in data: URL) throws {
    try files.createDirectory(
      at: data.appending(path: "data.ms/indexes"), withIntermediateDirectories: true)
    try version.write(
      to: data.appending(path: "data.ms/VERSION"), atomically: true, encoding: .utf8)
  }

  @Test func olderDataIsCopiedOnceAndUpgradedAndNewerDataIsRefused() throws {
    defer { try? files.removeItem(at: root) }
    let data = root.appending(path: "data")
    #expect(try Meilisearch.upgradeArguments(data: data, version: "1.60.2") == [])
    try write("1.60.2\n", in: data)
    #expect(try Meilisearch.upgradeArguments(data: data, version: "1.60.2") == [])
    #expect(Meilisearch.copies(in: data).isEmpty)
    try write("1.9.3", in: data)
    #expect(try Meilisearch.upgradeArguments(data: data, version: "1.60.2") == ["--upgrade-db"])
    let copy = data.appending(path: "data.ms-1.9.3")
    #expect(Meilisearch.copies(in: data).map(\.version) == ["1.9.3"])
    #expect(try String(contentsOf: copy.appending(path: "VERSION"), encoding: .utf8) == "1.9.3")
    try "half".write(to: data.appending(path: "data.ms/half"), atomically: true, encoding: .utf8)
    #expect(try Meilisearch.upgradeArguments(data: data, version: "1.60.2") == ["--upgrade-db"])
    #expect(!files.fileExists(atPath: copy.appending(path: "half").path))
    try write("1.61.0", in: data)
    #expect(throws: ServiceError.dataIsNewer(data: "1.61.0", program: "1.60.2")) {
      try Meilisearch.upgradeArguments(data: data, version: "1.60.2")
    }
  }

  @Test func theTwoPartLineIsMovedOnce() throws {
    defer { try? files.removeItem(at: root) }
    let name = "core-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let locations = Locations(root: root)
    #expect(Meilisearch.moveToOneLine(in: locations, defaults: defaults) == nil)
    try write("1.60.1", in: locations.service("meilisearch-1.60").appending(path: "data"))
    try files.createDirectory(at: locations.logs, withIntermediateDirectories: true)
    try "log".write(
      to: locations.logs.appending(path: "meilisearch-1.60.log"), atomically: true,
      encoding: .utf8)
    defaults.set(16799, forKey: "meilisearch-1_60Port")
    defaults.set(true, forKey: "meilisearch-1_60StartsAtOpen")
    #expect(Meilisearch.moveToOneLine(in: locations, defaults: defaults) == "meilisearch-1.60")
    #expect(
      files.fileExists(
        atPath: locations.service("meilisearch-1").appending(path: "data/data.ms/VERSION").path))
    #expect(!files.fileExists(atPath: locations.service("meilisearch-1.60").path))
    #expect(files.fileExists(atPath: locations.logs.appending(path: "meilisearch-1.log").path))
    #expect(defaults.integer(forKey: "meilisearch-1Port") == 16799)
    #expect(defaults.bool(forKey: "meilisearch-1StartsAtOpen"))
    #expect(defaults.object(forKey: "meilisearch-1_60Port") == nil)
    let program = InstalledProgram(name: "meilisearch", version: "1.60.2", directory: root)
    #expect(ServiceKind.meilisearch.port(of: program, in: defaults) == 16799)
    try write("1.61.0", in: locations.service("meilisearch-1.61").appending(path: "data"))
    #expect(Meilisearch.moveToOneLine(in: locations, defaults: defaults) == nil)
  }

  @Test(.enabled(if: builtPrograms?.installed("meilisearch") != nil))
  func dataOfAnEarlierVersionIsUpgradedAtTheStart() async throws {
    defer { try? files.removeItem(at: root) }
    let program = try #require(builtPrograms?.installed("meilisearch"))
    var parts = program.version.split(separator: ".").compactMap { Int($0) }
    guard parts.count == 3, parts[2] > 0 else { return }
    parts[2] -= 1
    let earlier = parts.map(String.init).joined(separator: ".")
    let locations = Locations(root: root)
    let data = locations.service("meilisearch-1").appending(path: "data")
    let port = 16728
    let address = "http://127.0.0.1:\(port)"
    let ask = { (arguments: [String]) in
      try? Tool.run("/usr/bin/curl", ["-fsS", "-m", "5"] + arguments)
    }
    func started() async throws -> ServiceProcess {
      let service = ServiceProcess(
        ServiceKind.meilisearch.command(program, port: port, in: locations))
      try await service.start()
      for _ in 0..<300 where ask(["\(address)/health"])?.contains("available") != true {
        try await Task.sleep(for: .milliseconds(100))
      }
      return service
    }
    var service = try await started()
    _ = ask([
      "-X", "POST", "-H", "Content-Type: application/json", "-d", #"[{"id":1,"title":"Lantern"}]"#,
      "\(address)/indexes/books/documents",
    ])
    let search = ["\(address)/indexes/books/search?q=lantern"]
    for _ in 0..<100 where ask(search)?.contains(#""id":1"#) != true {
      try await Task.sleep(for: .milliseconds(100))
    }
    await service.stop(killAfter: .seconds(30))
    #expect(Meilisearch.copies(in: data).isEmpty)
    try earlier.write(
      to: data.appending(path: "data.ms/VERSION"), atomically: true, encoding: .utf8)
    service = try await started()
    #expect(ask(search)?.contains(#""id":1"#) == true)
    #expect(Meilisearch.copies(in: data).map(\.version) == [earlier])
    for _ in 0..<100
    where (try? String(contentsOf: data.appending(path: "data.ms/VERSION"), encoding: .utf8))
      != program.version
    {
      try await Task.sleep(for: .milliseconds(100))
    }
    #expect(
      try String(contentsOf: data.appending(path: "data.ms/VERSION"), encoding: .utf8)
        == program.version)
    await service.stop(killAfter: .seconds(30))
    #expect(!somethingListens(on: port))
  }
}
