import Foundation

// note: Meilisearch opens a data folder only under the version that wrote it. An older folder is
// copied beside itself once (a clone on APFS) and upgraded by Meilisearch at its start; a newer
// one is refused, since it cannot go back.
public enum Meilisearch {
  public static func upgradeArguments(data: URL, version: String) throws -> [String] {
    let folder = data.appending(path: "data.ms")
    guard
      let written = (try? String(contentsOf: folder.appending(path: "VERSION"), encoding: .utf8))?
        .trimmingCharacters(in: .whitespacesAndNewlines), !written.isEmpty, written != version
    else { return [] }
    guard written.compare(version, options: .numeric) == .orderedAscending else {
      throw ServiceError.dataIsNewer(data: written, program: version)
    }
    let copy = data.appending(path: "data.ms-\(written)")
    if !FileManager.default.fileExists(atPath: copy.path) {
      try FileManager.default.copyItem(at: folder, to: copy)
    }
    return ["--upgrade-db"]
  }

  public static func copies(in data: URL) -> [(version: String, folder: URL)] {
    ((try? FileManager.default.contentsOfDirectory(atPath: data.path)) ?? [])
      .filter { $0.hasPrefix("data.ms-") }
      .sorted { $0.compare($1, options: .numeric) == .orderedAscending }
      .map { (String($0.dropFirst(8)), data.appending(path: $0)) }
  }

  // note: the line was the first two parts of the version at first ("meilisearch-1.60"); a
  // folder, a log and settings of that name are moved once to the one-part name when it is free.
  public static func moveToOneLine(in locations: Locations, defaults: UserDefaults) -> String? {
    let files = FileManager.default
    let services = locations.root.appending(path: "services")
    let now = ServiceKind.meilisearch.id + "-1"
    guard !files.fileExists(atPath: services.appending(path: now).path),
      let old = ((try? files.contentsOfDirectory(atPath: services.path)) ?? [])
        .filter({ $0.hasPrefix(now + ".") })
        .max(by: { $0.compare($1, options: .numeric) == .orderedAscending })
    else { return nil }
    ServiceKind.move(old, to: now, in: locations, defaults: defaults)
    return old
  }
}
