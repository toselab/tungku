import Foundation

public struct Backup: Identifiable, Equatable, Sendable {
  public let file: URL
  public let date: Date
  public let size: Int

  public var id: URL { file }
}

public enum Backups {
  public static func folder(server: String, database: String, in locations: Locations) -> URL {
    locations.root.appending(path: "backups/\(server)/\(database)")
  }

  public static func newest(server: String, in locations: Locations) -> Date? {
    let folder = locations.backups.appending(path: server)
    return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
      .compactMap { list(in: folder.appending(path: $0)).first?.date }.max()
  }

  public static func all(
    in locations: Locations
  ) -> [(server: String, database: String, backup: Backup)] {
    let names = { (folder: URL) in
      ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }
    return names(locations.backups).flatMap { server in
      names(locations.backups.appending(path: server)).flatMap { database in
        list(in: folder(server: server, database: database, in: locations))
          .map { (server, database, $0) }
      }
    }
  }

  public static func list(in folder: URL) -> [Backup] {
    let files = FileManager.default
    return ((try? files.contentsOfDirectory(atPath: folder.path)) ?? [])
      .filter { $0.hasSuffix(".sql.gz") || $0.hasSuffix(".archive.gz") }
      .compactMap { name in
        let file = folder.appending(path: name)
        guard let facts = try? files.attributesOfItem(atPath: file.path),
          let date = facts[.modificationDate] as? Date, let size = facts[.size] as? Int
        else { return nil }
        return Backup(file: file, date: date, size: size)
      }
      .sorted { ($0.date, $0.file.path) > ($1.date, $1.file.path) }
  }

  public static func newFile(
    in folder: URL, at date: Date = .now, label: String = "", suffix: String = ".sql.gz"
  ) -> URL {
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.dateFormat = "yyyy-MM-dd-HHmmss"
    let stamp = format.string(from: date)
    var file = folder.appending(path: "\(stamp)\(label.isEmpty ? "" : "-\(label)")\(suffix)")
    var count = 2
    let files = FileManager.default
    while files.fileExists(atPath: file.path) || files.fileExists(atPath: file.path + ".partial") {
      file = folder.appending(path: "\(stamp)-\(count)\(label.isEmpty ? "" : "-\(label)")\(suffix)")
      count += 1
    }
    files.createFile(atPath: file.path + ".partial", contents: nil)
    return file
  }
}
