import Foundation

public struct Leftover: Identifiable, Hashable, Sendable {
  public let title: String
  public let folder: URL
  public let root: URL
  public let again: String
  public var bytes = 0

  public var id: String { folder.path }
}

public struct RemovedSite: Codable, Hashable, Sendable, Identifiable {
  public var name: String
  public var folder: URL
  public var removed: Date
  public var database: SiteDatabase?

  public var id: String { "\(name) \(removed.timeIntervalSinceReferenceDate)" }

  public init(name: String, folder: URL, removed: Date, database: SiteDatabase?) {
    (self.name, self.folder, self.removed, self.database) = (name, folder, removed, database)
  }
}

public struct RemovedSites: Sendable {
  public let file: URL

  public init(file: URL) {
    self.file = file
  }

  public func all() -> [RemovedSite] {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let saved = try? Data(contentsOf: file)
    return saved.flatMap { try? decoder.decode([RemovedSite].self, from: $0) } ?? []
  }

  public func save(_ sites: [RemovedSite]) throws {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(sites).write(to: file, options: .atomic)
  }
}

// note: what a build leaves in a project and what the languages keep in the home folder.
// A build folder is named only beside the sign that its tool made it, and a cache only at
// the place its tool gave when asked (2026-12-21). .NET's bin and obj are left out: a bin
// folder is not always a build's. Upgrade path: more names, each with its sign.
public enum Maintenance {
  static var built: [(name: String, sign: String, again: String)] {
    [
      (
        "node_modules", "package.json",
        localized("npm install puts it back; the site needs it to run.")
      ),
      (
        "vendor", "vendor/composer/installed.json",
        localized("composer install puts it back; the site needs it to run.")
      ),
      (
        "vendor/bundle", "Gemfile",
        localized("bundle install puts it back; the site needs it to run.")
      ),
      (
        ".venv", ".venv/pyvenv.cfg",
        localized("python3 -m venv .venv and pip install put it back; the site needs it to run.")
      ),
      (
        "target", "target/CACHEDIR.TAG",
        localized("Cargo builds it again at the next start, which takes a while.")
      ),
      ("_build", "mix.exs", localized("Mix compiles it again at the next start.")),
      ("deps", "mix.exs", localized("mix deps.get puts it back; the site needs it to run.")),
      (".next", "next.config.ts", localized("Next.js builds it again at the next start.")),
      (".next", "next.config.mjs", localized("Next.js builds it again at the next start.")),
      (".next", "next.config.js", localized("Next.js builds it again at the next start.")),
    ]
  }

  static var kept: [(title: String, path: String)] {
    [
      (localized("Go's build cache"), "Library/Caches/go-build"),
      (localized("Go's modules"), "go/pkg/mod"),
      (localized("Cargo's registry"), ".cargo/registry"),
      (localized("Cargo's git sources"), ".cargo/git"),
      (localized("npm's cache"), ".npm"), (localized("pnpm's store"), "Library/pnpm/store"),
      (localized("Bun's cache"), ".bun/install/cache"),
      (localized("Deno's cache"), "Library/Caches/deno"),
      (localized("pip's cache"), "Library/Caches/pip"), (localized("uv's cache"), ".cache/uv"),
      (localized("Composer's cache"), "Library/Caches/composer"),
      (localized("Hex's packages"), ".hex/packages"),
      (localized("NuGet's packages"), ".nuget/packages"),
      (localized("NuGet's downloads"), ".local/share/NuGet/http-cache"),
    ]
  }

  private static func isFolder(_ url: URL) -> Bool {
    (try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])).map {
      $0.isDirectory == true && $0.isSymbolicLink != true
    } ?? false
  }

  public static func buildFolders(in project: URL) -> [Leftover] {
    var found: [Leftover] = []
    for kind in built where !found.contains(where: { $0.title == kind.name }) {
      let folder = project.appending(path: kind.name)
      guard FileManager.default.fileExists(atPath: project.appending(path: kind.sign).path),
        isFolder(folder)
      else { continue }
      found.append(Leftover(title: kind.name, folder: folder, root: project, again: kind.again))
    }
    return found
  }

  public static func caches(in home: URL) -> [Leftover] {
    kept.compactMap { kind in
      let folder = home.appending(path: kind.path)
      let isEmpty = (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty
      guard isFolder(folder), isEmpty == false else { return nil }
      return Leftover(
        title: kind.title, folder: folder, root: home,
        again: localized("Downloaded or built again when a project needs it."))
    }
  }

  public static func measured(_ items: [Leftover]) -> [Leftover] {
    items.map {
      var item = $0
      item.bytes = Locations.size(of: item.folder)
      return item
    }
  }

  // note: deletes at once, not into the Trash. Only a real folder is taken, at a place inside
  // its root that no link leads out of. Go writes its modules read-only, so a folder that
  // refuses is made writable and tried once more.
  public static func clear(_ item: Leftover) throws {
    let (folder, root) = (item.folder.standardizedFileURL, item.root.standardizedFileURL)
    let inside = String(folder.path.dropFirst(root.path.count + 1))
    guard folder.path.hasPrefix(root.path + "/"), !inside.isEmpty, isFolder(folder),
      root.resolvingSymlinksInPath().appending(path: inside).path
        == folder.resolvingSymlinksInPath().path
    else {
      throw SiteProblem(
        message: localized("\(item.title) is not a folder of its own in \(root.path)."))
    }
    let files = FileManager.default
    do {
      try files.removeItem(at: folder)
    } catch {
      chmod(folder.path, 0o755)
      let below = files.enumerator(at: folder, includingPropertiesForKeys: [.isDirectoryKey])
      while let entry = below?.nextObject() as? URL {
        if isFolder(entry) { chmod(entry.path, 0o755) }
      }
      try files.removeItem(at: folder)
    }
  }
}
