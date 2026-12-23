import Foundation

public struct ClientTarget: Sendable {
  public let kind: ServiceKind
  public let program: InstalledProgram
  public let port: Int

  public init(kind: ServiceKind, program: InstalledProgram, port: Int) {
    self.kind = kind
    self.program = program
    self.port = port
  }
}

public enum Launchers {
  public static func folder(in locations: Locations) -> URL {
    locations.root.appending(path: "bin")
  }

  @discardableResult
  public static func write(
    in locations: Locations, options: PHPOptions = PHPOptions(),
    clients: [ClientTarget] = [], command: (name: String, arguments: [String])? = nil
  ) throws -> [String] {
    let files = FileManager.default
    let folder = folder(in: locations)
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    var scripts: [String: String] = [:]
    let lines = PHP.lines(in: locations)
    let newest = lines.keys.max { $0.compare($1, options: .numeric) == .orderedAscending }
    let composer = ServiceKind.composer.installed(in: locations).first.map {
      quoted($0.directory.appending(path: ServiceKind.composer.executable).path)
    }
    for (line, program) in lines {
      let settings = PHP.instance(of: line, in: locations).appending(path: "php-cli.ini")
      try files.createDirectory(
        at: PHP.sessions(of: line, in: locations), withIntermediateDirectories: true)
      try PHP.settings(program, line: line, locations: locations, options: options)
        .write(to: settings, atomically: true, encoding: .utf8)
      let keys = settings.deletingLastPathComponent().appending(path: PHP.keySettings)
      try PHP.keyDefaults.write(to: keys, atomically: true, encoding: .utf8)
      let php =
        "OS_ACTIVITY_MODE=disable OPENSSL_CONF=${OPENSSL_CONF:-\(quoted(keys.path))} "
        + "exec \(quoted(program.directory.appending(path: "bin/php").path)) "
        + "-c \(quoted(settings.path))"
      scripts["php\(line)"] = "\(php) \"$@\""
      if let composer { scripts["composer\(line)"] = "\(php) \(composer) \"$@\"" }
    }
    if let newest {
      let ofSites = SiteStore(folder: locations.root.appending(path: "sites")).all()
        .filter { $0.php.map { lines[$0] != nil } == true }
        .sorted { $0.folder.path.count > $1.folder.path.count }
      for tool in ["php"] + (composer == nil ? [] : ["composer"]) {
        let own = { (line: String) in quoted(folder.appending(path: "\(tool)\(line)").path) }
        scripts[tool] =
          (["case \"$PWD/\" in"]
          + ofSites.flatMap { site in
            Set([site.folder.path, physical(site.folder)]).sorted().map {
              "\(quoted($0 + "/"))*) exec \(own(site.php ?? newest)) \"$@\" ;;"
            }
          }
          + [
            "esac", "d=$PWD", "while [ -n \"$d\" ]; do",
            "  if [ -r \"$d/.php-version\" ]; then",
            "    IFS=\" \t\r\" read -r v <\"$d/.php-version\"",
            "    case $v in *.*.*) v=${v%.*} ;; esac",
            "    [ -x \(quoted(folder.path))/\(tool)\"$v\" ] && exec \(quoted(folder.path))/\(tool)\"$v\" \"$@\"",
            missing("PHP", newest),
            "    break", "  fi", "  d=${d%/*}", "done", "exec \(own(newest)) \"$@\"",
          ]).joined(separator: "\n")
      }
    }
    for (index, program) in ServiceKind.node.installed(in: locations).enumerated() {
      let line = ServiceKind.node.line(of: program)
      let bin = program.directory.appending(path: "bin")
      let global = global(ofNode: line, in: locations).appending(path: "bin")
      let start =
        "[ -n \"$NPM_CONFIG_PREFIX\" ] || "
        + "export NPM_CONFIG_PREFIX=\(quoted(global.deletingLastPathComponent().path))\n"
        + "PATH=\(quoted(global.path)):\(quoted(bin.path)):\"$PATH\" "
      for tool in ["node", "npm", "npx"] {
        var script = "\(start)exec \(quoted(bin.appending(path: tool).path)) \"$@\""
        if index == 0, tool == "npm" {
          let own = "\(quoted(folder.path))/\"$n\""
          script =
            [
              "\(start)\(quoted(bin.appending(path: tool).path)) \"$@\"", "s=$?",
              "for f in \(quoted(global.path))/*; do", "  n=${f##*/}",
              "  [ -e \"$f\" ] && [ ! -e \(own) ] && "
                + "printf '#!/bin/sh\\n\(nodeCommand("%s", bin: bin))\\n' \"$f\" "
                + ">\(own) && chmod 755 \(own)",
              "done", "exit $s",
            ].joined(separator: "\n")
        }
        scripts["\(tool)\(line)"] = script
        if index == 0 {
          let named = "\(quoted(folder.path))/\(tool)\"$v\""
          scripts[tool] =
            [
              "d=$PWD", "while [ -n \"$d\" ]; do",
              "  for f in .nvmrc .node-version; do",
              "    if [ -r \"$d/$f\" ]; then",
              "      IFS=\" \t\r\" read -r v <\"$d/$f\"", "      v=${v#v}", "      v=${v%%.*}",
              "      [ -x \(named) ] && exec \(named) \"$@\"",
              missing("Node.js", line),
              "      break 2", "    fi", "  done", "  d=${d%/*}", "done",
              "exec \(quoted(folder.appending(path: "\(tool)\(line)").path)) \"$@\"",
            ].joined(separator: "\n")
        }
      }
      if index == 0 {
        for name in (try? files.contentsOfDirectory(atPath: global.path)) ?? []
        where scripts[name] == nil {
          scripts[name] = nodeCommand(global.appending(path: name).path, bin: bin)
        }
      }
    }
    for target in clients {
      let line = target.kind.line(of: target.program)
      for (tool, script) in tools(of: target) {
        scripts["\(tool)\(line)"] = script
        if scripts[tool] == nil { scripts[tool] = script }
      }
    }
    let pythons = ServiceKind.python.installed(in: locations)
    var current: Set<String> = []
    for runtime in ServiceKind.runtimes {
      let programs = runtime.kind.installed(in: locations)
      guard let program = programs.first else { continue }
      if let versionFile = runtime.versionFile {
        let newest = runtime.kind.line(of: program)
        let roots =
          CertificateAuthority(folder: locations.root.appending(path: "certs"))
          .writeRoots().map { "export SSL_CERT_FILE=\"${SSL_CERT_FILE:-\($0.path)}\"\n" } ?? ""
        for program in programs {
          let line = runtime.kind.line(of: program)
          let bin = self.current(program, line: line, in: locations).appending(path: "bin")
          current.insert("\(program.name)-\(line)")
          let own =
            runtime.kind == .python
            ? python(bin)
            : ruby(bin, line: line, links: line == newest ? folder : nil, in: locations)
          for (tool, script) in own { scripts["\(tool)\(line)"] = roots + script }
        }
        for command in runtime.commands {
          let plain = (command as NSString).lastPathComponent
          scripts[plain] = chooser(
            runtime.kind.name, tool: numbered[plain] ?? plain, file: versionFile, newest: newest,
            folder: folder)
        }
        continue
      }
      let directory = program.directory.path
      let first = (runtime.commands[0] as NSString).deletingLastPathComponent
      let others =
        (runtime.kind == .elixir ? ServiceKind.erlang.installed(in: locations).prefix(1) : [])
        + (runtime.kind == .uv ? pythons[...] : [])
      let home =
        (runtime.home.map { "export \($0)=\(quoted(directory))\n" } ?? "")
        + (runtime.kind == .go ? goCountsNothing : "")
        + (runtime.kind == .uv && !pythons.isEmpty ? usesOurPython : "")
      let path =
        ([first.isEmpty ? directory : "\(directory)/\(first)"]
        + others.map { $0.directory.appending(path: "bin").path }).map(quoted)
      for command in runtime.commands
      where files.fileExists(atPath: program.directory.appending(path: command).path) {
        scripts[(command as NSString).lastPathComponent] =
          home + "export DO_NOT_TRACK=1 DOTNET_CLI_TELEMETRY_OPTOUT=1 DENO_NO_UPDATE_CHECK=1 "
          + "DOTNET_GENERATE_ASPNET_CERTIFICATE=false\n"
          + "PATH=\(path.joined(separator: ":")):\"$PATH\" "
          + "exec \(quoted("\(directory)/\(command)")) \"$@\""
      }
    }
    if let ruby = ServiceKind.ruby.installed(in: locations).first {
      let line = ServiceKind.ruby.line(of: ruby)
      let gems = gems(of: line, in: locations).appending(path: "bin")
      for name in (try? files.contentsOfDirectory(atPath: gems.path)) ?? []
      where scripts[name] == nil {
        scripts[name] = gemCommand(gems.appending(path: name).path, line: line, folder: folder)
      }
    }
    let links = locations.root.appending(path: "current")
    for name in (try? files.contentsOfDirectory(atPath: links.path)) ?? []
    where !current.contains(name) {
      try? files.removeItem(at: links.appending(path: name))
    }
    if let command {
      scripts[command.name] = "exec \(command.arguments.map(quoted).joined(separator: " ")) \"$@\""
    }
    for (name, script) in scripts {
      let file = folder.appending(path: name)
      try "#!/bin/sh\n\(script)\n".write(to: file, atomically: true, encoding: .utf8)
      try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }
    for name in (try? files.contentsOfDirectory(atPath: folder.path)) ?? []
    where scripts[name] == nil {
      try? files.removeItem(at: folder.appending(path: name))
    }
    return scripts.keys.sorted()
  }

  // note: Go counts its commands in a file of the home folder unless its own settings file says
  // "off"; no variable switches that, so the launcher writes the file when there is none.
  static let goCountsNothing =
    "m=\"$HOME/Library/Application Support/go/telemetry\"\n"
    + "[ -e \"$m/mode\" ] || { /bin/mkdir -p \"$m\" && echo off >\"$m/mode\"; }\n"

  static let usesOurPython = "export UV_PYTHON_PREFERENCE=\"${UV_PYTHON_PREFERENCE:-system}\"\n"

  public static let numbered = ["python3": "python", "pip3": "pip"]

  public static func commands(of kind: ServiceKind, line: String) -> [String] {
    guard let runtime = ServiceKind.runtimes.first(where: { $0.kind == kind }) else { return [] }
    let plain = runtime.commands.map { ($0 as NSString).lastPathComponent }
    guard runtime.versionFile != nil else { return plain }
    return plain
      + plain.map { numbered[$0] ?? $0 }.reduce(into: [String]()) { names, name in
        if !names.contains("\(name)\(line)") { names.append("\(name)\(line)") }
      }
  }

  // note: a line's programs are reached through a link that keeps its name across updates:
  // a Python environment records the folder of the Python that made it.
  static func current(_ program: InstalledProgram, line: String, in locations: Locations) -> URL {
    let files = FileManager.default
    let link = locations.root.appending(path: "current/\(program.name)-\(line)")
    if (try? files.destinationOfSymbolicLink(atPath: link.path)) != program.directory.path {
      try? files.createDirectory(
        at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
      try? files.removeItem(at: link)
      try? files.createSymbolicLink(at: link, withDestinationURL: program.directory)
    }
    return link
  }

  static func python(_ bin: URL) -> [String: String] {
    let python = quoted(bin.appending(path: "python3").path)
    return [
      "python": "exec \(python) \"$@\"",
      "pip": "PIP_DISABLE_PIP_VERSION_CHECK=1 exec \(python) -m pip \"$@\"",
    ]
  }

  public static func global(ofNode line: String, in locations: Locations) -> URL {
    locations.service("node-\(line)").appending(path: "global")
  }

  // note: what npm install -g adds goes to the data folder, so an update of Node.js keeps
  // it; a package's own command (tsc, vite) gets a launcher when npm ends and at every
  // later write, for the newest line only.
  static func nodeCommand(_ file: String, bin: URL) -> String {
    "PATH=\"\(bin.path)\":\"$PATH\" exec \"\(file)\" \"$@\""
  }

  public static func gems(of line: String, in locations: Locations) -> URL {
    locations.service("ruby-\(line)").appending(path: "gems")
  }

  // note: gems go to the data folder, so an update of Ruby keeps them; a gem's own command
  // (rails, puma) gets a launcher when gem ends and at every later write. Commands that
  // bundle installs get theirs at the next write; bundle exec runs them before that.
  static func ruby(
    _ bin: URL, line: String, links folder: URL?, in locations: Locations
  ) -> [String: String] {
    let gems = gems(of: line, in: locations)
    let ruby = quoted(bin.appending(path: "ruby").path)
    let start =
      "export GEM_HOME=\(quoted(gems.path))\n"
      + "PATH=\(quoted(gems.path + "/bin")):\(quoted(bin.path)):\"$PATH\" "
    var scripts = ["ruby": "\(start)exec \(ruby) \"$@\""]
    for tool in ["gem", "bundle", "irb", "rake"] {
      scripts[tool] = "\(start)exec \(ruby) \(quoted(bin.appending(path: tool).path)) \"$@\""
    }
    if let folder {
      let own = "\(quoted(folder.path))/\"$n\""
      scripts["gem"] =
        [
          "\(start)\(ruby) \(quoted(bin.appending(path: "gem").path)) \"$@\"", "s=$?",
          "for f in \(quoted(gems.path + "/bin"))/*; do", "  n=${f##*/}",
          "  [ -f \"$f\" ] && [ ! -e \(own) ] && "
            + "printf '#!/bin/sh\\n\(gemCommand("%s", line: line, folder: folder))\\n' \"$f\" "
            + ">\(own) && chmod 755 \(own)",
          "done", "exit $s",
        ].joined(separator: "\n")
    }
    return scripts
  }

  static func gemCommand(_ file: String, line: String, folder: URL) -> String {
    "exec \"\(folder.appending(path: "ruby\(line)").path)\" \"\(file)\" \"$@\""
  }

  static func chooser(
    _ name: String, tool: String, file: String, newest: String, folder: URL
  ) -> String {
    let named = "\(quoted(folder.path))/\(tool)\"$v\""
    return [
      "d=$PWD", "while [ -n \"$d\" ]; do",
      "  if [ -r \"$d/\(file)\" ]; then",
      "    IFS=\" \t\r\" read -r v <\"$d/\(file)\"",
      "    v=${v#ruby-}", "    case $v in *.*.*) v=${v%.*} ;; esac",
      "    [ -x \(named) ] && exec \(named) \"$@\"",
      missing(name, newest),
      "    break", "  fi", "  d=${d%/*}", "done",
      "exec \(quoted(folder.appending(path: "\(tool)\(newest)").path)) \"$@\"",
    ].joined(separator: "\n")
  }

  static func missing(_ name: String, _ used: String) -> String {
    "    case $v in ''|*[!0-9.]*) ;; "
      + "*) echo \"\(name) $v is not installed here: using \(used).\" >&2 ;; esac"
  }

  static func tools(of target: ClientTarget) -> [(String, String)] {
    let run = { (tool: String) in
      quoted(target.program.directory.appending(path: "bin/\(tool)").path)
    }
    let server = "--host=127.0.0.1 --port=\(target.port) --user=root"
    switch target.kind {
    case .postgresql:
      let server =
        "PGHOST=\"${PGHOST:-127.0.0.1}\" PGPORT=\"${PGPORT:-\(target.port)}\" "
        + "PGUSER=\"${PGUSER:-postgres}\""
      return ["psql", "pg_dump", "pg_restore", "createdb", "dropdb"].map {
        ($0, "\(server) exec \(run($0)) \"$@\"")
      }
    case .mysql:
      return ["mysql", "mysqldump", "mysqladmin"].map { ($0, "exec \(run($0)) \(server) \"$@\"") }
    case .mariadb:
      let plugins = quoted(target.program.directory.appending(path: "lib/plugin").path)
      return ["mariadb", "mariadb-dump", "mariadb-admin"].map {
        ($0, "exec \(run($0)) \(server) --skip-ssl --plugin-dir=\(plugins) \"$@\"")
      }
    case .valkey, .redis:
      let tool = "\(target.kind.id)-cli"
      return [(tool, "exec \(run(tool)) -p \(target.port) \"$@\"")]
    case .mongodb:
      let settings = "\"$HOME/.mongodb/mongosh\""
      return [
        (
          "mongosh",
          "[ -e \(settings)/config ] || { mkdir -p \(settings) && "
            + "echo '{\"enableTelemetry\":false}' >\(settings)/config; }\n"
            + "exec \(run("mongosh")) \"${@:-mongodb://127.0.0.1:\(target.port)}\""
        )
      ]
    default:
      return []
    }
  }

  static func physical(_ folder: URL) -> String {
    guard let real = realpath(folder.path, nil) else { return folder.path }
    defer { free(real) }
    return String(cString: real)
  }

  static func quoted(_ text: String) -> String {
    "'\(text.replacing("'", with: "'\\''"))'"
  }
}
