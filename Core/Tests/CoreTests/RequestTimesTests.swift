import Foundation
import Testing

@testable import Core

@Suite struct RequestTimesTests {
  @Test func theSlowestAddressesComeFirstAndLinesWithoutATimeAreLeftOut() throws {
    let start = "a.local 127.0.0.1 - - [18/Dec/2026:05:00:00 +0600]"
    let text = """
      \(start) "GET /slow?page=2 HTTP/1.1" 200 512 1500000
      \(start) "GET /slow HTTP/1.1" 200 512 300000
      \(start) "GET /slow?x=\\"1\\" HTTP/1.1" 200 512 200000
      \(start) "GET /fast HTTP/1.1" 304 - 900
      \(start) "POST /api/save HTTP/2.0" 500 12 2000000
      \(start) "GET /old HTTP/1.1" 200 512
      \(start) "-" 408 -
      not a request
      """
    let found = RequestTimes.slowest(in: text.split(separator: "\n"))
    #expect(found.map(\.path) == ["/api/save", "/slow", "/fast"])
    #expect(found[1].count == 3)
    #expect(found[1].longest == .milliseconds(1500) && found[1].usual == .milliseconds(300))
    #expect(RequestTimes.slowest(in: text.split(separator: "\n"), limit: 1).count == 1)
    let file = FileManager.default.temporaryDirectory.appending(path: "ct-\(UUID()).log")
    defer { try? FileManager.default.removeItem(at: file) }
    try text.write(to: file, atomically: true, encoding: .utf8)
    let read = RequestTimes.slowest(inLog: file)
    #expect(read.requests == 5 && read.slowest == found)
    #expect(RequestTimes.slowest(inLog: file.appendingPathExtension("gone")).requests == 0)
  }

  @Test func aTraceGivesTheStatementsAndCallsOfItsRequest() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "ct \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: root) }
    let (logs, traces) = (root.appending(path: "logs"), root.appending(path: "traces"))
    for folder in [logs, traces] {
      try files.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    let site = Site(name: "shop", folder: URL(filePath: "/s/shop"))
    let entry = { (level: Int, id: Int, at: String, name: String, file: String, given: [String]) in
      (["\(level)", "\(id)", "0", at, "1", name, "0", "", file, "\(id + 1)", "\(given.count)"]
        + given).joined(separator: "\t")
    }
    let leave = { (level: Int, id: Int, at: String) in "\(level)\t\(id)\t1\t\(at)\t1" }
    let (own, vendor) = ("/s/shop/app/Shop.php", "/s/shop/vendor/db/Connection.php")
    let handle = "class CurlHandle {  }"
    let lines = [
      "Version: 3.5.3", "File format: 4", "TRACE START [2026-12-18 17:06:47.118564]",
      entry(1, 0, "0.0001", "{main}", "/s/shop/public/index.php", []),
      entry(2, 1, "0.0010", "Shop->list", own, []),
      entry(
        3, 2, "0.0011", "PDO->prepare", vendor, [#"'select *\n  from items where name = \'a\''"#]),
      leave(3, 2, "0.0012"),
      entry(3, 3, "0.0020", "PDOStatement->execute", vendor, ["[0 => 1]"]),
      leave(3, 3, "0.0045"),
      leave(2, 1, "0.0050"),
      entry(2, 4, "0.0060", "mysqli_query", own, ["class mysqli {  }", "'select 1'", "0"]),
      leave(2, 4, "0.0061"),
      entry(
        2, 5, "0.0070", "curl_setopt_array", vendor,
        [handle, #"[52 => FALSE, 10002 => 'https://api.example/a b', 13 => 5]"#]),
      leave(2, 5, "0.0071"),
      entry(2, 6, "0.0072", "curl_setopt", vendor, [handle, "10018", "'agent'"]),
      leave(2, 6, "0.0073"),
      entry(2, 7, "0.0080", "curl_exec", vendor, [handle]),
      leave(2, 7, "0.1080"),
      entry(2, 8, "0.1090", "file_get_contents", own, ["'/s/shop/notes.txt'"]),
      leave(2, 8, "0.1091"),
      entry(2, 9, "0.1100", "fopen", own, ["'http://127.0.0.1:9/x'", "'r'"]),
      leave(1, 0, "0.1200"),
      "\t\t\t0.1201\t1", "TRACE END   [2026-12-18 17:06:47.120637]", "",
    ]
    let text = lines.joined(separator: "\n")
    let calls = RequestTrace.calls(inTrace: text, of: site.folder)
    #expect(calls.map(\.id) == [3, 4, 7])
    #expect(
      calls.map(\.text) == [
        "select * from items where name = 'a'", "select 1", "https://api.example/a b",
      ])
    #expect(calls.map(\.isQuery) == [true, true, false])
    #expect(calls.map(\.time) == [.microseconds(2500), .microseconds(100), .milliseconds(100)])
    #expect(calls.map(\.place) == ["app/Shop.php:2", "app/Shop.php:5", "public/index.php:1"])

    let log = [
      "- 200 12 GET /style.css HTTP/1.1", "aB3@-x 200 120000 POST /items?page=2 HTTP/1.1",
      "open 200 5 GET /open HTTP/1.1", "../x 200 5 GET / HTTP/1.1", "gone 500 9 GET /gone HTTP/1.1",
    ]
    try log.joined(separator: "\n").write(
      to: RequestTrace.log(of: site, in: logs), atomically: true, encoding: .utf8)
    let write = { (name: String, said: String) in
      try said.write(to: traces.appending(path: name), atomically: true, encoding: .utf8)
    }
    try write("trace.aB3@-x.xt", text)
    try write("trace.open.xt", lines.dropLast(2).joined(separator: "\n"))
    try write("trace.stray.xt", text)
    let found = RequestTrace.collect(of: site, logs: logs, traces: traces)
    #expect(found.map(\.id) == ["aB3@-x"] && found[0].calls == calls)
    #expect(found[0].method == "POST" && found[0].path == "/items?page=2")
    #expect(found[0].status == 200 && found[0].time == .milliseconds(120))
    RequestTrace.clear(traces)
    #expect(
      try files.contentsOfDirectory(atPath: traces.path).sorted() == [
        "trace.open.xt", "trace.stray.xt",
      ])
    RequestTrace.clear(traces, olderThan: 0)
    #expect(try files.contentsOfDirectory(atPath: traces.path).isEmpty)

    var options = PHPOptions()
    (options.traceFolder, options.tracedSites) = (traces, ["shop"])
    let kept = try JSONDecoder().decode(PHPOptions.self, from: JSONEncoder().encode(options))
    #expect(kept == PHPOptions())
  }
}
