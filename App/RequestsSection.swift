import Core
import SwiftUI

struct RequestsSection: View {
  let model: AppModel
  let site: Site
  @State private var found: (requests: Int, slowest: [RequestTime]) = (0, [])
  @State private var shown: RequestTrace?

  var body: some View {
    Section {
      ForEach(found.slowest) { row in
        LabeledContent {
          Text(
            row.count == 1
              ? "\(Self.spoken(row.longest)) longest, \(Self.spoken(row.usual)) usual, 1 request"
              : """
              \(Self.spoken(row.longest)) longest, \(Self.spoken(row.usual)) usual, \
              \(String(row.count)) requests
              """)
        } label: {
          Text(row.path).monospaced().lineLimit(1).truncationMode(.middle)
        }
      }
      LabeledContent {
        Button("Refresh") { Task { await refresh() } }
          .accessibilityLabel("Refresh the slowest requests")
      } label: {
        Text(
          found.requests == 0
            ? "No request with a time yet"
            : found.requests == 1
              ? "Among the last 1 request" : "Among the last \(found.requests) requests")
      }
    } header: {
      Text("Slowest Requests")
    } footer: {
      Text(
        """
        The time the web server took to answer each address, the site's own program included. \
        Read from the site's access log.
        """)
    }
    .task(id: site.name) { await refresh() }
    if model.canRecord(site) {
      Section {
        Toggle(
          "Record queries and calls",
          isOn: Binding(
            get: { model.records(site) }, set: { model.setRecords(site, $0) }))
        ForEach((model.recordedRequests[site.name] ?? []).reversed()) { request in
          LabeledContent {
            Button(Self.counts(of: request)) { shown = request }
              .accessibilityLabel("Show the queries and calls of \(request.path)")
          } label: {
            Text("\(request.method) \(request.path)").monospaced().lineLimit(1)
              .truncationMode(.middle)
            Text("\(String(request.status)), \(Self.spoken(request.time))")
          }
        }
      } header: {
        Text("Queries and Calls")
      } footer: {
        Text(
          """
          While this is on, Xdebug writes down what every request of this site does, which \
          makes the site several times slower. \(appName) keeps the database statements \
          and the calls to other servers of the last \(AppModel.requestsKept) requests and \
          deletes the rest. The switch goes off when \(appName) quits.
          """)
      }
      .sheet(item: $shown) { RequestSheet(request: $0) }
    }
  }

  private func refresh() async {
    found = await model.slowestRequests(of: site)
    await model.collectRequests()
  }

  static func counts(of request: RequestTrace) -> String {
    let queries = request.calls.count(where: \.isQuery)
    let others = request.calls.count - queries
    let asked = queries == 1 ? localized("1 query") : localized("\(String(queries)) queries")
    let called = others == 1 ? localized("1 call") : localized("\(String(others)) calls")
    return localized("\(asked), \(called)")
  }

  static func spoken(_ time: Duration) -> String {
    let parts = time.components
    let milliseconds = Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
    if milliseconds < 0.5 { return localized("under 1 ms") }
    return milliseconds >= 1000
      ? localized("\((milliseconds / 1000).formatted(.number.precision(.fractionLength(2)))) s")
      : localized("\(Int(milliseconds.rounded()).formatted(.number.grouping(.never))) ms")
  }
}

struct RequestSheet: View {
  let request: RequestTrace
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    Form {
      Section {
        ForEach(request.calls) { call in
          VStack(alignment: .leading, spacing: 4) {
            Text(call.text.isEmpty ? localized("(text not found)") : call.text)
              .font(.callout).monospaced().textSelection(.enabled)
            Text(
              """
              \(call.isQuery ? localized("Query") : localized("Call")), \
              \(RequestsSection.spoken(call.time)), \(call.place)
              """
            )
            .font(.callout).foregroundStyle(.secondary)
          }
        }
        if request.calls.isEmpty { Text("No query and no call in this request.") }
      } header: {
        Text("\(request.method) \(request.path)")
      } footer: {
        Text(
          """
          \(RequestsSection.counts(of: request)) in a request the web server answered with \
          \(String(request.status)) after \(RequestsSection.spoken(request.time)). The times \
          include the recording. A statement that is prepared first is shown with the \
          text prepared last before it ran.
          """)
      }
    }
    .formStyle(.grouped)
    .frame(width: 640, height: 520)
    .toolbar {
      ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
    }
  }
}

extension AppModel {
  static let requestsKept = 20
  var traceFolder: URL { locations.root.appending(path: "traces") }

  func canRecord(_ site: Site) -> Bool {
    guard site.proxy == nil, !site.usesNginx,
      let program = site.php.flatMap({ PHP.lines(in: locations)[$0] })
    else { return false }
    return PHP.loadable(program).contains("xdebug")
  }

  func records(_ site: Site) -> Bool { phpOptions.tracedSites?.contains(site.name) == true }

  func setRecords(_ site: Site, _ isOn: Bool, keeping: Bool = false) {
    recordingEnds.removeValue(forKey: site.name)?.cancel()
    var traced = phpOptions.tracedSites ?? []
    if isOn { traced.insert(site.name) } else { traced.remove(site.name) }
    let files = FileManager.default
    if !keeping { recordedRequests[site.name] = nil }
    if isOn {
      try? files.createDirectory(at: traceFolder, withIntermediateDirectories: true)
    } else {
      try? files.removeItem(at: RequestTrace.log(of: site, in: locations.logs))
    }
    (phpOptions.tracedSites, phpOptions.traceFolder) =
      traced.isEmpty ? (nil, nil) : (traced, traceFolder)
    guard traced.isEmpty else { return }
    Task {
      try? await web?.apply()
      if phpOptions.traceFolder == nil { try? files.removeItem(at: traceFolder) }
    }
  }

  func collectRequests() async {
    guard let traced = phpOptions.tracedSites else { return }
    let (logs, traces) = (locations.logs, traceFolder)
    for site in sites where traced.contains(site.name) {
      let new = await Task.detached {
        RequestTrace.collect(of: site, logs: logs, traces: traces)
      }.value
      guard !new.isEmpty, records(site) else { continue }
      recordedRequests[site.name] = Array(
        ((recordedRequests[site.name] ?? []) + new).suffix(Self.requestsKept))
    }
    await Task.detached { RequestTrace.clear(traces) }.value
  }
}
