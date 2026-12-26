import Foundation

public enum AgentSkill {
  public static func name(command: String, language: String, version: String) -> String {
    "\(command)-\(language)-v\(version)".lowercased()
      .split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.joined(separator: "-")
  }

  public static func line(
    _ command: String, _ words: String, _ meaning: String, width: Int = 28
  ) -> String {
    "\(command) \(words)\(String(repeating: " ", count: max(1, width - words.count)))\(meaning)"
  }

  // note: a few lines for the agents that work in a project's folder, kept between two marks
  // in the project's AGENTS.md (in its CLAUDE.md when the folder has that and no AGENTS.md).
  // Only the lines between the marks are ever replaced or taken out; a file left empty by
  // that goes too. Written in English, as the command answers.
  public static func noteFile(in folder: URL) -> URL {
    let files = FileManager.default
    let (agents, claude) = (
      folder.appending(path: "AGENTS.md"), folder.appending(path: "CLAUDE.md")
    )
    return !files.fileExists(atPath: agents.path) && files.fileExists(atPath: claude.path)
      ? claude : agents
  }

  public static func note(
    app: String, command: String, bin: String, site: String, address: String, served: String
  ) -> String {
    """
    ## This site on this Mac

    \(app) serves this folder at \(address) (\(served)).

    - What \(app) can do, each with its command, and what it does not offer: `\(command) features`
    - What this site needs and lacks: `\(command) site check \(site)`
    - Its settings and commands: `\(command) site info \(site)`; its logs: `\(command) logs \(site)`
    - Start and stop it with what it uses: `\(command) start \(site)`, `\(command) stop \(site)`
    - When the shell does not find `\(command)`, it is `"\(bin)/\(command)"`.
    - Do not install a second web server, database or PHP for this project, and change no file \
    in the data folder of \(app): ask `\(command) features` first.
    """
  }

  public static func hasNote(marked mark: String, in folder: URL) -> Bool {
    (try? String(contentsOf: noteFile(in: folder), encoding: .utf8))?
      .contains("<!-- \(mark):start") == true
  }

  public static func write(_ note: String?, marked mark: String, in folder: URL) throws {
    let file = noteFile(in: folder)
    let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    if let first = lines.firstIndex(where: { $0.hasPrefix("<!-- \(mark):start") }),
      let last = lines[first...].firstIndex(of: "<!-- \(mark):end -->")
    {
      lines.removeSubrange(first...last)
    }
    while lines.last?.isEmpty == true { lines.removeLast() }
    if let note {
      if !lines.isEmpty { lines.append("") }
      lines += ["<!-- \(mark):start, written by its own app: change it there -->", note]
      lines.append("<!-- \(mark):end -->")
    }
    if lines.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
      try? FileManager.default.removeItem(at: file)
      return
    }
    try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
  }

  // note: what the MCP server says of itself when an agent connects: the rules in short, for an
  // agent that has no folder of skills. The whole text is the skill the app writes.
  public static func instructions(app: String, skills: String) -> String {
    """
    \(app) runs the local development sites, web server, databases and language versions of \
    this Mac. Call status before you change anything, and name a site or a service as status \
    prints it; a site is also found by the path of its project's folder. site_add serves an \
    existing folder at https://name.local, site_new makes a new project, site_clone takes \
    one from Git, mail reads what a site sent, and logs reads the end of a site's or a \
    service's log, its PHP errors included. Call features before \
    you say that something cannot be done or advise a setting: it lists what the app can do, \
    each with its tool or command, and what it does not offer. When a project does not run, \
    call site_check: it lists what the site lacks in the order to mend it. Do the first, then \
    call it again. connections gives the host, port, user and password of a database or a \
    cache with its lines for .env, and site_write_env writes them into a project after the \
    person agreed. A site's command is one program with its arguments, without ; & | < or >. \
    read_settings reads what the tools that change settings also print, and changes nothing. \
    PHP, the databases and the caches are shared by every site: before you change one, name the \
    sites that use it to the person. Name to the person every site, database and backup you made \
    for a test, since you cannot remove them. \
    Never remove a site, a program or a database: only the person does that, in the window of \
    \(app). Opening a site \
    or its mail, updating and quitting have no tool either: tell the person. An install asks \
    the person each time and may be refused; do not ask twice. A question that nobody answers \
    closes after two minutes and changes nothing: tell the person, then ask again. A refusal \
    names a switch in the Settings of \(app), under Terminal & Agents: tell the person, and do \
    not reach the same end another way. A site that is not started answers 503: start the site. \
    The full guidelines of this version, one folder per language: \(skills)
    """
  }
}
