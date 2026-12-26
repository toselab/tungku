import Core
import SwiftUI

struct LogLine: Equatable, Sendable {
  let text: String
  let level: LogLevel
}

extension LogLevel {
  var sign: String {
    switch self {
    case .error: "✕"
    case .warning: "!"
    case .info: " "
    }
  }
}

struct LogTail: Equatable, Sendable {
  var lines: [LogLine] = []
  var size = 0
  var changed: Date?
}

extension Color {
  static let logError = adaptive(
    light: NSColor(srgbRed: 0.72, green: 0.07, blue: 0.05, alpha: 1), dark: .systemRed)
  static let logWarning = adaptive(
    light: NSColor(srgbRed: 0.56, green: 0.32, blue: 0, alpha: 1), dark: .systemOrange)

  private static func adaptive(light: NSColor, dark: NSColor) -> Color {
    Color(
      nsColor: NSColor(name: nil) {
        $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
      })
  }
}

struct LogsView: View {
  let model: AppModel
  @State private var source: LogSource?
  @State private var tail = LogTail()
  @State private var filter = ""
  @State private var least = LogLevel.info

  private var shown: [LogLine] {
    tail.lines.filter {
      $0.level >= least && (filter.isEmpty || $0.text.localizedCaseInsensitiveContains(filter))
    }
  }

  private var text: AttributedString {
    var whole = AttributedString()
    for line in shown {
      var part = AttributedString(line.text + "\n")
      switch line.level {
      case .error: part.foregroundColor = .logError
      case .warning: part.foregroundColor = .logWarning
      case .info: break
      }
      whole.append(part)
    }
    return whole
  }

  private var facts: String {
    let counted = { (level: LogLevel) in tail.lines.count { $0.level == level } }
    let (all, errors, warnings) = (tail.lines.count, counted(.error), counted(.warning))
    return [
      all == 1
        ? localized("\(shown.count) of 1 line") : localized("\(shown.count) of \(all) lines"),
      errors == 1 ? localized("1 error") : localized("\(errors) errors"),
      warnings == 1 ? localized("1 warning") : localized("\(warnings) warnings"),
      tail.size.formatted(.byteCount(style: .file, spellsOutZero: false)),
      tail.changed.map { localized("changed \($0.formatted(date: .omitted, time: .standard))") },
    ].compactMap(\.self).joined(separator: " · ")
  }

  var body: some View {
    let files = model.logSources
    let merged =
      files.count > 1 ? [LogSource(title: localized("All Logs"), file: model.logFolder)] : []
    let unwritten = source.map { [$0] }?.filter { !(merged + files).contains($0) } ?? []
    let sources = merged + files + unwritten
    let chosen = Binding(get: { source }, set: { source = $0 })
    VStack(spacing: 0) {
      if !sources.isEmpty {
        VStack(alignment: .leading, spacing: 8) {
          HStack {
            Picker("Log", selection: chosen) {
              ForEach(sources) { log in
                Label {
                  Text(log.title)
                } icon: {
                  model.tile(of: log).image
                }
                .tag(LogSource?.some(log))
              }
            }
            .labelsHidden().fixedSize()
            Spacer()
            TextField("Filter", text: $filter, prompt: Text("Filter"))
              .textFieldStyle(.roundedBorder).labelsHidden().frame(maxWidth: 220)
            Button("Show in Finder") {
              NSWorkspace.shared.activateFileViewerSelecting([source?.file ?? model.logFolder])
            }
          }
          Picker("Lines to show", selection: $least) {
            Text("All Lines").tag(LogLevel.info)
            Text("Warnings and Errors").tag(LogLevel.warning)
            Text("Errors").tag(LogLevel.error)
          }
          .pickerStyle(.segmented).labelsHidden().fixedSize()
          Text(facts).font(.callout).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal).padding(.vertical, 8)
        Divider()
      }
      if sources.isEmpty {
        ContentUnavailableView(
          "No Logs Yet", systemImage: "text.alignleft",
          description: Text("A log appears when a service or a site first runs.")
        )
        .frame(maxHeight: .infinity)
      } else if shown.isEmpty {
        ContentUnavailableView(
          tail.lines.isEmpty ? "This Log Is Empty" : "No Lines Match",
          systemImage: "text.alignleft",
          description: Text(
            tail.lines.isEmpty
              ? "The server, site or command it belongs to writes here while it runs."
              : "Choose All Lines or clear the filter.")
        )
        .frame(maxHeight: .infinity)
      } else {
        ScrollView([.vertical, .horizontal]) {
          HStack(alignment: .top, spacing: 8) {
            Text(shown.map(\.level.sign).joined(separator: "\n")).accessibilityHidden(true)
            Text(text).textSelection(.enabled)
          }
          .font(.callout.monospaced())
          .lineHeight(.exact(points: 16))
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding()
        }
        .defaultScrollAnchor(.bottomLeading)
        .defaultScrollAnchor(.topLeading, for: .alignment)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .navigationTitle("Logs")
    .onChange(of: model.wantedLog, initial: true) {
      guard let wanted = model.wantedLog else { return }
      source =
        model.logSources.first { $0.file.path == wanted.path }
        ?? LogSource(title: wanted.lastPathComponent, file: wanted)
      model.wantedLog = nil
    }
    .task(id: source) {
      if source == nil { source = LogsView.lastWritten(of: model.logSources) }
      while !Task.isCancelled, let file = source?.file {
        let latest = await Task.detached { [folder = model.logFolder, all = model.logSources] in
          file == folder ? LogsView.merged(all) : LogsView.tail(of: file)
        }.value
        if latest != tail { tail = latest }
        try? await Task.sleep(for: .seconds(1))
      }
    }
  }

  nonisolated static func lastWritten(of sources: [LogSource]) -> LogSource? {
    let written = sources.compactMap { source -> (source: LogSource, date: Date)? in
      let facts = try? source.file.resourceValues(
        forKeys: [.fileSizeKey, .contentModificationDateKey])
      guard let date = facts?.contentModificationDate, facts?.fileSize != 0 else { return nil }
      return (source, date)
    }
    return written.max { $0.date < $1.date }?.source ?? sources.first
  }

  nonisolated static func merged(
    _ sources: [LogSource], count: Int = 500, least: LogLevel = .info,
    since: Date = .distantPast
  ) -> LogTail {
    var all: [(time: Date, line: LogLine)] = []
    var whole = LogTail()
    for source in sources {
      let tail = tail(of: source.file, count: 200)
      whole.size += tail.size
      whole.changed = [whole.changed, tail.changed].compactMap(\.self).max()
      var time = Date.distantPast
      for line in tail.lines {
        time = LogTime.date(in: line.text) ?? time
        guard line.level >= least, time >= since else { continue }
        all.append((time, LogLine(text: "\(source.title)  \(line.text)", level: line.level)))
      }
    }
    whole.lines = all.enumerated()
      .sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }
      .suffix(count).map(\.element.line)
    return whole
  }

  nonisolated static func tail(of file: URL, count: Int = 500) -> LogTail {
    guard let handle = try? FileHandle(forReadingFrom: file) else { return LogTail() }
    defer { try? handle.close() }
    let (size, most) = ((try? handle.seekToEnd()) ?? 0, UInt64(256 * 1024))
    try? handle.seek(toOffset: size > most ? size - most : 0)
    let text = String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
    let lines = text.split(separator: "\n").dropFirst(size > most ? 1 : 0).suffix(count)
    return LogTail(
      lines: lines.map { LogLine(text: String($0), level: LogLevel(line: String($0))) },
      size: Int(size),
      changed: try? file.resourceValues(forKeys: [.contentModificationDateKey])
        .contentModificationDate)
  }
}
