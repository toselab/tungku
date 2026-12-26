import Core
import SwiftUI

struct NodeView: View {
  let model: AppModel
  let version: String
  @State private var users: [String]?

  var body: some View {
    let line = ServiceKind.node.line(ofVersion: version)
    let tools = ["node", "npm", "npx"]
    let isNewest = model.nodeVersions.first == version
    Page(
      title: "Node.js \(line)", summary: ServiceKind.node.summary,
      status: localized("With npm and npx"), tile: Tile(.node)
    ) {
      UpdateSection(model: model, kind: .node, version: version)
      Section {
        LabeledContent("Version", value: version)
        UsersRow(users: users)
      }
    } trailing: {
      Section {
        LabeledContent(
          "Commands",
          value: ((isNewest ? tools : []) + tools.map { "\($0)\(line)" }).formatted())
      } header: {
        Text("Terminal")
      } footer: {
        Text(
          """
          For front-end builds in a site's folder, such as npm install and npm run build. A \
          site that runs its own server uses one of these as its start command.
          """)
      }
      RemoveVersionSection(model: model, kind: .node, version: version)
    }
    .pageToolbar()
    .task(id: version) { users = model.sites(using: .node, line: line) }
  }
}

struct UsersRow: View {
  let users: [String]?

  var body: some View {
    if let users {
      LabeledContent(
        "Used by", value: users.isEmpty ? localized("No site") : users.formatted())
    }
  }
}

struct RuntimeView: View {
  let model: AppModel
  let kind: ServiceKind
  let version: String
  @State private var users: [String]?

  private var note: String? {
    switch kind {
    case .python:
      localized(
        """
        The plain commands follow a project's .python-version file. Packages go into a \
        project's own environment: python3 -m venv .venv.
        """)
    case .ruby:
      localized(
        """
        The plain commands follow a project's .ruby-version file. Gems are kept apart from \
        Ruby, so an update keeps them.
        """)
    case .elixir:
      model.runtimeVersions.first { $0.kind == .erlang }
        .map { localized("Runs on Erlang \($0.version).") }
        ?? localized("Elixir needs Erlang: add it from the Add menu.")
    default: nil
    }
  }

  var body: some View {
    let line = kind.line(ofVersion: version)
    Page(
      title: "\(kind.name) \(line)", summary: kind.summary,
      status: localized("In Terminal and in a site's commands"), tile: Tile(kind)
    ) {
      UpdateSection(model: model, kind: kind, version: version)
      Section {
        LabeledContent("Version", value: version)
        UsersRow(users: users)
      } footer: {
        if let origin = kind.origin { Text(origin) }
      }
    } trailing: {
      Section {
        LabeledContent("Commands", value: Launchers.commands(of: kind, line: line).formatted())
      } header: {
        Text("Terminal")
      } footer: {
        Text(
          (note.map { "\($0) " } ?? "")
            + localized(
              """
              For a site that runs its own server, use one of these as its start command; \
              \(appName) gives it an address and HTTPS.
              """))
      }
      RemoveVersionSection(model: model, kind: kind, version: version)
    }
    .pageToolbar()
    .task(id: "\(kind.id) \(version)") { users = model.sites(using: kind, line: line) }
  }
}
