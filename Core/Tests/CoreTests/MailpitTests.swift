import Foundation
import Testing

@testable import Core

@Suite struct MailpitTests {
  @Test(.enabled(if: ["mailpit", "httpd"].allSatisfy { builtPrograms?.installed($0) != nil }))
  func catchesMailAndShowsItOverHTTPSUnderItsOwnName() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "c m \(UUID().uuidString.prefix(8))")
    defer { try? files.removeItem(at: root) }
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    let built = try #require(builtPrograms)
    try files.createSymbolicLink(
      at: root.appending(path: "programs"), withDestinationURL: built.programs)
    let locations = Locations(root: root)
    let (http, https, smtp) = (16441, 16442, 16443)
    let page = ServiceKind.mailPagePort(forSMTP: smtp)
    let program = try #require(locations.installed("mailpit"))
    let catcher = ServiceProcess(ServiceKind.mailpit.command(program, port: smtp, in: locations))
    let site = Site(
      name: "ct-mail-\(UUID().uuidString.prefix(6).lowercased())", folder: program.directory,
      proxy: page)
    let web = WebServer(
      program: try #require(locations.installed("httpd")), locations: locations, httpPort: http,
      httpsPort: https, authorityName: "Core Tests Local Authority", tools: { [site] })
    do {
      try await catcher.start()
      try await web.start()
      for _ in 0..<100 where !(somethingListens(on: page) && somethingListens(on: https)) {
        try await Task.sleep(for: .milliseconds(100))
      }
      let mail = root.appending(path: "mail.txt")
      try "From: a@example.test\r\nTo: b@example.test\r\nSubject: engine check\r\n\r\nhello\r\n"
        .write(to: mail, atomically: true, encoding: .utf8)
      _ = try Tool.run(
        "/usr/bin/curl",
        [
          "-sS", "-m", "10", "--url", "smtp://127.0.0.1:\(smtp)", "--mail-from", "a@example.test",
          "--mail-rcpt", "b@example.test", "-T", mail.path,
        ])
      let secure = ["-sS", "-m", "10", "-k", "--resolve", "\(site.address):\(https):127.0.0.1"]
      let list = "https://\(site.address):\(https)/api/v1/messages"
      let listed = try Tool.run("/usr/bin/curl", secure + [list])
      #expect(listed.contains("\"Subject\":\"engine check\""))
      if let php = PHP.lines(in: locations).max(by: { $0.key < $1.key }) {
        var options = PHPOptions()
        options.mailCommand = ServiceKind.mailCommand(program, port: smtp)
        let settings = root.appending(path: "php.ini")
        try PHP.settings(php.value, line: php.key, locations: locations, options: options)
          .write(to: settings, atomically: true, encoding: .utf8)
        let sent = try Tool.run(
          php.value.directory.appending(path: "bin/php").path,
          [
            "-n", "-c", settings.path, "-r",
            "var_dump(mail('b@example.test', 'php check', 'hello', 'From: a@example.test'));",
          ])
        #expect(sent.contains("bool(true)"))
        let relisted = try Tool.run("/usr/bin/curl", secure + [list])
        #expect(relisted.contains("\"Subject\":\"php check\""))
      }
      if let other = try? Tool.run("/usr/sbin/ipconfig", ["getifaddr", "en0"])
        .trimmingCharacters(in: .whitespacesAndNewlines), !other.isEmpty
      {
        let refused = try Tool.run(
          "/usr/bin/curl",
          secure + ["--interface", other, "-o", "/dev/null", "-w", "%{http_code}", list])
        #expect(refused == "403")
        #expect(
          (try? Tool.run("/usr/bin/curl", ["-sS", "-m", "3", "http://\(other):\(page)/"])) == nil)
      }
      let folder = root.appending(path: "Sites/mine")
      try files.createDirectory(at: folder, withIntermediateDirectories: true)
      await #expect(throws: SiteProblem.self) {
        try await web.save(Site(name: "mailpit", folder: folder))
      }
    } catch {
      Issue.record(error)
    }
    await web.stop()
    await catcher.stop()
    #expect(!somethingListens(on: smtp) && !somethingListens(on: page))
  }
}
