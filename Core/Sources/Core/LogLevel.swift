import Foundation

// note: reads the three ways the servers here write a time (2026-12-15 22:07:01, 15/Dec/2026
// 22:07:01, Dec 15 22:07:01 2026), to the second; a line without one keeps its place after
// the line before it.
public enum LogTime {
  static let months = [
    "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
  ]

  public static func date(in line: String) -> Date? {
    let start = line.prefix(90)
    var parts = DateComponents()
    var words: [Substring] = []
    if let found = start.firstMatch(
      of: /(\d{4})[-\/](\d{2})[-\/](\d{2})[ T](\d{2}):(\d{2}):(\d{2})(?:\.\d+)?(Z)?/)
    {
      words = [found.1, found.2, found.3, found.4, found.5, found.6]
      if found.7 != nil { parts.timeZone = .gmt }
    } else if let found = start.firstMatch(
      of: /(\d{1,2})[-\/ ]([A-Z][a-z]{2})[-\/ ](\d{4})[ :](\d{2}):(\d{2}):(\d{2})/)
    {
      words = [found.3, found.2, found.1, found.4, found.5, found.6]
    } else if let found = start.firstMatch(
      of: /([A-Z][a-z]{2}) +(\d{1,2}) (\d{2}):(\d{2}):(\d{2})(?:\.\d+)? (\d{4})/)
    {
      words = [found.6, found.1, found.2, found.3, found.4, found.5]
    } else {
      return nil
    }
    let numbers = words.map { Int($0) ?? months.firstIndex(of: String($0)).map { $0 + 1 } ?? 0 }
    (parts.year, parts.month, parts.day) = (numbers[0], numbers[1], numbers[2])
    (parts.hour, parts.minute, parts.second) = (numbers[3], numbers[4], numbers[5])
    return Calendar(identifier: .gregorian).date(from: parts)
  }
}

public enum LogLevel: Int, Sendable, Comparable, CaseIterable {
  case info, warning, error

  public static func < (first: LogLevel, second: LogLevel) -> Bool {
    first.rawValue < second.rawValue
  }

  public init(line: String) {
    let words = { (pattern: Regex<(Substring, Substring)>) in
      line.contains(pattern.ignoresCase().wordBoundaryKind(.simple))
    }
    if let status = line.firstMatch(of: #/" ([1-5])\d\d /#)?.1 {
      self = status == "5" ? .error : status == "4" ? .warning : .info
    } else if words(/\b(error|fatal|crit|critical|emerg|panic)\b/) {
      self = .error
    } else if words(/\b(warn|warning)\b/) {
      self = .warning
    } else {
      self = .info
    }
  }
}
