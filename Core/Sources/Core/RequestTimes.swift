import Foundation

public struct RequestTime: Identifiable, Equatable, Sendable {
  public let path: String
  public let count: Int
  public let longest: Duration
  public let usual: Duration

  public var id: String { path }
}

// note: reads the time Apache writes as the last field of a site's access log (%D, in
// microseconds); a line from before that field existed has no time and is left out.
public enum RequestTimes {
  public static func time(in line: Substring) -> (path: String, time: Duration)? {
    guard let open = line.firstIndex(of: "\""),
      let close = line.range(of: "\" ", options: .backwards), open < close.lowerBound
    else { return nil }
    let after = line[close.upperBound...].split(separator: " ")
    let request = line[line.index(after: open)..<close.lowerBound].split(separator: " ")
    guard after.count == 3, let micros = Int64(after[2]), request.count >= 2 else { return nil }
    let path = request[1].prefix { $0 != "?" }
    return (String(path), .microseconds(micros))
  }

  public static func slowest(in lines: some Sequence<Substring>, limit: Int = 8) -> [RequestTime] {
    Dictionary(grouping: lines.compactMap(time(in:)), by: \.path)
      .map { path, found in
        let times = found.map(\.time).sorted()
        return RequestTime(
          path: path, count: times.count, longest: times[times.count - 1],
          usual: times[times.count / 2])
      }
      .sorted { ($1.longest, $0.path) < ($0.longest, $1.path) }
      .prefix(limit).map(\.self)
  }

  public static func slowest(inLog file: URL, lines count: Int = 2000, limit: Int = 8)
    -> (requests: Int, slowest: [RequestTime])
  {
    let lines = lastLines(of: file).suffix(count)
    return (lines.count { time(in: $0) != nil }, slowest(in: lines, limit: limit))
  }

  static func lastLines(of file: URL) -> [Substring] {
    guard let handle = try? FileHandle(forReadingFrom: file) else { return [] }
    defer { try? handle.close() }
    let (size, most) = ((try? handle.seekToEnd()) ?? 0, UInt64(512 * 1024))
    try? handle.seek(toOffset: size > most ? size - most : 0)
    let text = String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
    return Array(text.split(separator: "\n").dropFirst(size > most ? 1 : 0))
  }
}
