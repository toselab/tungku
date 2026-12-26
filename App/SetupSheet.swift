import Core
import SwiftUI

extension AppModel {
  func setupSteps(for site: Site) -> [SetupStep] {
    ProjectSetup.steps(in: site.folder, hasDatabase: site.database != nil)
  }

  func setupLog(of site: Site) -> URL {
    locations.logs.appending(path: "setup-\(site.name).log")
  }

  func run(_ step: SetupStep, of site: Site) async -> Bool {
    guard let web else { return false }
    let (environment, log) = (web.commandEnvironment(of: site), setupLog(of: site))
    let work = Task {
      await ProjectSetup.run(step, in: site.folder, environment: environment, log: log) == 0
    }
    Caller.call?.ends(work)
    return await work.value
  }

  // note: the steps in their order, until one fails; the answer names each step that ran.
  func setUp(_ site: Site, _ steps: [SetupStep]) async -> (isDone: Bool, lines: [String]) {
    try? FileManager.default.removeItem(at: setupLog(of: site))
    var lines: [String] = []
    for step in steps {
      let isDone = await run(step, of: site)
      lines.append("\(isDone ? "ok" : "FAILED")\t\(step.command)")
      if !isDone { return (false, lines + ["log\t\(setupLog(of: site).path)"]) }
    }
    return (true, lines)
  }
}

struct SetupSheet: View {
  let model: AppModel
  let site: Site
  @Environment(\.dismiss) private var dismiss
  @State private var steps: [SetupStep] = []
  @State private var results: [String: Bool] = [:]
  @State private var running: String?
  @State private var output = ""

  var body: some View {
    Form {
      Section {
        ForEach($steps) { $step in
          Toggle(isOn: $step.isOn) {
            HStack {
              VStack(alignment: .leading) {
                Text(step.title)
                Text(step.command).monospaced().foregroundStyle(.secondary)
              }
              Spacer()
              if running == step.id {
                ProgressView().controlSize(.small)
              } else if let isDone = results[step.id] {
                Label(
                  isDone ? "Done" : "Failed",
                  systemImage: isDone ? "checkmark.circle.fill" : "xmark.octagon.fill"
                )
                .foregroundStyle(isDone ? .green : .red)
              }
            }
          }
          .disabled(running != nil)
        }
      } header: {
        Text("Set Up \(site.title ?? site.name)")
      } footer: {
        Text(
          """
          Each step runs in the site's folder with \(appName)'s commands, one after another. \
          A step that fails stops the rest; what it printed is below and in Logs.
          """)
      }
      if !output.isEmpty {
        Section("Output") {
          Text(output).font(.callout).monospaced().textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }
    .formStyle(.grouped)
    .frame(width: 560, height: 560)
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button(results.isEmpty ? "Cancel" : "Done") { dismiss() }.disabled(running != nil)
      }
      ToolbarItem(placement: .confirmationAction) {
        Button("Run") { Task { await run() } }
          .disabled(running != nil || !steps.contains(where: \.isOn))
      }
    }
    .task { steps = model.setupSteps(for: site) }
    .task(id: running) {
      while running != nil, !Task.isCancelled {
        read()
        try? await Task.sleep(for: .seconds(1))
      }
    }
  }

  private func read() {
    let text = (try? String(contentsOf: model.setupLog(of: site), encoding: .utf8)) ?? ""
    output = text.split(separator: "\n", omittingEmptySubsequences: false).suffix(40)
      .joined(separator: "\n")
  }

  private func run() async {
    results = [:]
    try? FileManager.default.removeItem(at: model.setupLog(of: site))
    for step in steps where step.isOn {
      running = step.id
      let isDone = await model.run(step, of: site)
      results[step.id] = isDone
      if !isDone { break }
    }
    running = nil
    read()
  }
}
