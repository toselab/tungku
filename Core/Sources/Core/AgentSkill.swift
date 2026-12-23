import Foundation

public enum AgentSkill {
  public static func name(command: String, language: String, version: String) -> String {
    "\(command)-\(language)-v\(version)".lowercased()
      .split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.joined(separator: "-")
  }

  public static func line(_ command: String, _ words: String, _ meaning: String) -> String {
    "\(command) \(words)\(String(repeating: " ", count: max(1, 28 - words.count)))\(meaning)"
  }

  // note: what the MCP server says of itself when an agent connects: the rules in short, for an
  // agent that has no folder of skills. The whole text is the skill the app writes.
  public static func instructions(app: String, skills: String) -> String {
    """
    \(app) runs the local development sites, web server, databases and language versions of \
    this Mac. Call status before you change anything, and name a site or a service as status \
    prints it. Never remove anything: only the person does that, in the window of \(app). An \
    install asks the person each time and may be refused; do not ask twice. A refusal names a \
    switch in the Settings of \(app), under Terminal & Agents: tell the person, and do not \
    reach the same end another way. A site that is not started answers 503: start the site. \
    The full guidelines of this version, one folder per language: \(skills)
    """
  }
}
