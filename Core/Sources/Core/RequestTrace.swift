import Foundation

// note: what one request of a PHP site asked of a database and of other servers, read from the
// function trace Xdebug writes for that request. The web server gives every request of
// a recorded site an id, writes it into a log of its own with the request and its time, and
// hands it to PHP, where Xdebug names the trace after it. A statement that is prepared and then
// executed is named by the latest prepared text, and a call by the latest address given to
// curl, since the trace does not say which object a call belongs to; curl's multi interface is
// not read. A site behind nginx or with its own server is not recorded.
public struct RequestTrace: Identifiable, Equatable, Sendable {
  public struct Call: Identifiable, Equatable, Sendable {
    public let id: Int
    public let isQuery: Bool
    public let text: String
    public let time: Duration
    public let place: String
  }

  public let id: String
  public let method: String
  public let path: String
  public let status: Int
  public let time: Duration
  public let calls: [Call]

  public static let logFormat = "%{UNIQUE_ID}e %>s %D %r"
  public static func settings(_ folder: URL) -> [String] {
    [
      "xdebug.output_dir = \(Apache.quoted(folder.path))", "xdebug.trace_format = 1",
      "xdebug.use_compression = 0", "xdebug.trace_output_name = trace.%U",
    ]
  }

  public static func log(of site: Site, in logs: URL) -> URL {
    logs.appending(path: "site-\(site.name)-traced.log")
  }

  private static let statements: Set<Substring> = [
    "PDO->exec", "PDO->query", "mysqli->query", "mysqli->real_query", "mysqli_query",
    "mysqli_real_query", "pg_query", "pg_query_params", "SQLite3->exec", "SQLite3->query",
    "SQLite3->querySingle",
  ]
  private static let prepares: Set<Substring> = [
    "PDO->prepare", "mysqli->prepare", "mysqli_prepare", "pg_prepare", "SQLite3->prepare",
  ]
  private static let executes: Set<Substring> = [
    "PDOStatement->execute", "mysqli_stmt->execute", "mysqli_stmt_execute", "pg_execute",
    "SQLite3Stmt->execute",
  ]
  private static let addresses: Set<Substring> = ["curl_init", "curl_setopt", "curl_setopt_array"]
  private static let fetches: Set<Substring> = ["file_get_contents", "fopen"]

  static func words(_ value: Substring) -> String? {
    guard value.hasPrefix("'"), value.count >= 2 else { return nil }
    let inner =
      value.hasSuffix("'...") ? value.dropFirst().dropLast(4) + "…" : value.dropFirst().dropLast()
    return inner.replacing("\\'", with: "'").replacing("\\n", with: " ")
      .split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  public static func calls(inTrace text: String, of folder: URL) -> [Call] {
    var places: [(file: Substring, line: Substring)] = []
    var open: [Substring: (isQuery: Bool, text: String, start: Double, place: String)] = [:]
    var (prepared, address, calls) = ("", "", [Call]())
    let real = try? folder.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath
    let roots = [real, folder.path].compactMap(\.self).map { $0 + "/" }
    for line in text.split(separator: "\n") {
      let fields = line.split(separator: "\t", maxSplits: 11, omittingEmptySubsequences: false)
      guard fields.count >= 5, let level = Int(fields[0]), let time = Double(fields[3]) else {
        continue
      }
      if fields[2] == "1" {
        if let begun = open.removeValue(forKey: fields[1]), let id = Int(fields[1]) {
          calls.append(
            Call(
              id: id, isQuery: begun.isQuery, text: begun.text,
              time: .microseconds(Int64(((time - begun.start) * 1e6).rounded())),
              place: begun.place))
        }
        continue
      }
      guard fields.count >= 10, fields[2] == "0" else { continue }
      if places.count <= level {
        places += Array(repeating: ("", ""), count: level + 1 - places.count)
      }
      places[level] = (fields[8], fields[9])
      let name = fields[5]
      let isStatement = statements.contains(name)
      guard
        isStatement || name == "curl_exec" || prepares.contains(name) || executes.contains(name)
          || addresses.contains(name) || fetches.contains(name)
      else { continue }
      let given = fields.count == 12 ? fields[11].split(separator: "\t") : []
      let said = given.prefix(3).compactMap(words).last
      if prepares.contains(name) {
        prepared = said ?? prepared
        continue
      }
      if addresses.contains(name) {
        let found =
          name == "curl_init"
          ? said
          : name == "curl_setopt"
            ? (given.dropFirst().first == "10002" ? said : nil)
            : fields[11].firstMatch(of: /10002 => ('(?:[^'\\]|\\.)*')/).flatMap { words($0.1) }
        address = found ?? address
        continue
      }
      let isFetch = fetches.contains(name)
      if isFetch, said?.hasPrefix("http://") != true, said?.hasPrefix("https://") != true {
        continue
      }
      let isQuery = isStatement || executes.contains(name)
      let from =
        places[1...level].last { !$0.file.contains("/vendor/") && !$0.file.isEmpty }
        ?? places[level]
      let file = from.file.dropFirst(roots.first { from.file.hasPrefix($0) }?.count ?? 0)
      open[fields[1]] = (
        isQuery, isStatement || isFetch ? said ?? "" : isQuery ? prepared : address, time,
        "\(file):\(from.line)"
      )
    }
    return calls.sorted { $0.id < $1.id }
  }

  // note: a request is read once its line is in the log, which the web server writes when the
  // request has ended; its trace is then deleted. A trace nobody asked for, or one whose line
  // was never found, is deleted after a minute.
  public static func collect(of site: Site, logs: URL, traces: URL) -> [RequestTrace] {
    let files = FileManager.default
    return RequestTimes.lastLines(of: log(of: site, in: logs)).compactMap { line in
      let parts = line.split(separator: " ", maxSplits: 4)
      guard parts.count >= 4, parts[0].wholeMatch(of: /[A-Za-z0-9@_-]+/) != nil,
        let status = Int(parts[1]), let micros = Int64(parts[2])
      else { return nil }
      let file = traces.appending(path: "trace.\(parts[0]).xt")
      guard let data = try? Data(contentsOf: file),
        data.suffix(200).range(of: Data("TRACE END".utf8)) != nil
      else { return nil }
      try? files.removeItem(at: file)
      return RequestTrace(
        id: String(parts[0]), method: String(parts[3]),
        path: parts.count == 5 ? String(parts[4].split(separator: " ")[0]) : "",
        status: status, time: .microseconds(micros),
        calls: calls(inTrace: String(decoding: data, as: UTF8.self), of: site.folder))
    }
  }

  public static func clear(_ traces: URL, olderThan age: TimeInterval = 60) {
    let files = FileManager.default
    let found = try? files.contentsOfDirectory(
      at: traces, includingPropertiesForKeys: [.contentModificationDateKey])
    for file in found ?? [] where file.pathExtension == "xt" {
      let changed = try? file.resourceValues(forKeys: [.contentModificationDateKey])
        .contentModificationDate
      if Date.now.timeIntervalSince(changed ?? .distantPast) >= age {
        try? files.removeItem(at: file)
      }
    }
  }
}
