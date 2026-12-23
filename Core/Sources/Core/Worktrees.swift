import Foundation

// note: a git worktree of a site's folder is served as a site of its own at
// <branch>.<site>.local. It is read from the files git keeps in .git/worktrees, so no
// git program is needed. A branch site is never saved: it is made again from its site each time
// the web server writes its settings, has the site's PHP version, web server, public folder
// and sharing, no commands, and is started and stopped with its site. A site with its own
// server has none: each branch would need a port and a command.
public enum Worktrees {
  public static func list(of folder: URL) -> [(branch: String, folder: URL)] {
    let files = FileManager.default
    let kept = folder.appending(path: ".git/worktrees")
    let names = ((try? files.contentsOfDirectory(atPath: kept.path)) ?? []).sorted()
    return names.compactMap { name in
      let read = { (file: String) in
        (try? String(contentsOf: kept.appending(path: "\(name)/\(file)"), encoding: .utf8))?
          .trimmingCharacters(in: .whitespacesAndNewlines)
      }
      guard let link = read("gitdir") else { return nil }
      let tree = URL(filePath: link).deletingLastPathComponent()
      var isFolder: ObjCBool = false
      guard files.fileExists(atPath: tree.path, isDirectory: &isFolder), isFolder.boolValue
      else { return nil }
      let head = read("HEAD") ?? ""
      let branch = head.hasPrefix("ref: refs/heads/") ? String(head.dropFirst(16)) : name
      return (branch, tree)
    }
  }

  public static func label(_ branch: String) -> String {
    let letters = branch.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }
    return String(letters).split(separator: "-").joined(separator: "-")
  }

  public static func sites(of site: Site, taken: Set<String>) -> [Site] {
    guard site.proxy == nil else { return [] }
    var taken = taken
    return list(of: site.folder).compactMap { branch, folder in
      let label = String(label(branch).prefix(57 - min(site.name.count, 40)))
        .trimmingCharacters(in: ["-"])
      var copy = site
      copy.name = "\(label)-\(site.name)"
      copy.folder = folder
      copy.extraNames = ["\(label).\(site.address)"]
      copy.title = "\(site.title ?? site.name): \(branch)"
      (copy.commands, copy.startsAtOpen) = (nil, nil)
      guard !label.isEmpty, copy.problem == nil, taken.isDisjoint(with: copy.names) else {
        return nil
      }
      taken.formUnion(copy.names)
      return copy
    }
  }
}
