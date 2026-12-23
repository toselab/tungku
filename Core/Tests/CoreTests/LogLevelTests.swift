import Foundation
import Testing

@testable import Core

@Suite struct LogLevelTests {
  @Test(arguments: [
    ("[Tue Dec 15 17:11:02 2026] [mpm_event:notice] [pid 1] AH00489: resuming", LogLevel.info),
    ("[Tue Dec 15 17:11:02 2026] [ssl:warn] [pid 1] AH01909: no name", .warning),
    ("[Tue Dec 15 17:11:02 2026] [proxy_fcgi:error] [pid 1] AH01071: Got error", .error),
    ("127.0.0.1 - - [15/Dec/2026:17:00:00 +0600] \"GET /error HTTP/2.0\" 200 512", .info),
    ("127.0.0.1 - - [15/Dec/2026:17:00:00 +0600] \"GET /gone HTTP/1.1\" 404 196", .warning),
    ("127.0.0.1 - - [15/Dec/2026:17:00:00 +0600] \"POST /pay HTTP/1.1\" 500 20", .error),
    ("[15-Dec-2026 17:00:00] NOTICE: fpm is running, pid 4", .info),
    ("[15-Dec-2026 17:00:00] WARNING: [pool www] child 7 said into stderr", .warning),
    ("PHP Fatal error:  Uncaught Exception in /site/index.php:3", .error),
    ("2026-12-15T11:00:00.000000Z 0 [Warning] [MY-010068] [Server] CA certificate", .warning),
    ("2026-12-15T11:00:00.000000Z 0 [ERROR] [MY-010119] [Server] Aborting", .error),
    ("2026-12-15 17:00:00.000 +06 [91] LOG:  database system is ready", .info),
    ("2026-12-15 17:00:00.000 +06 [91] FATAL:  role \"shop\" does not exist", .error),
    ("time=\"2026/12/15 17:00:00\" level=warning msg=\"no auth\"", .warning),
    ("[2026-12-15 17:00:00] local.ERROR: SQLSTATE[HY000] [2002]", .error),
    ("error_log = /logs/php-8.5.log", .info),
  ])
  func aLineHasTheLevelItsOwnWordsOrItsStatusSay(line: String, level: LogLevel) {
    #expect(LogLevel(line: line) == level)
  }

  @Test(arguments: [
    "shop.local 127.0.0.1 - - [15/Dec/2026:09:25:11 +0600] \"GET / HTTP/2.0\" 200 140542",
    "[Tue Dec 15 09:25:11.157992 2026] [ssl:warn] [pid 93327:tid 8700056320] AH01909",
    "[15-Dec-2026 09:25:11] NOTICE: fpm is running, pid 8395",
    "8373:M 15 Dec 2026 09:25:11.048 * Ready to accept connections tcp",
    "2026-12-15 09:25:11.123 +06 [411] LOG:  database system is ready",
    "2026/12/15 09:25:11 [notice] 1#1: start worker processes",
    "[2026-12-15 09:25:11] local.ERROR: SQLSTATE[HY000] [2002]",
    "time=\"2026/12/15 09:25:11\" level=warning msg=\"no auth\"",
  ])
  func theTimeOfALineIsReadInEveryFormTheServersWrite(line: String) throws {
    var parts = DateComponents()
    (parts.year, parts.month, parts.day, parts.hour, parts.minute, parts.second) =
      (2026, 12, 15, 9, 25, 11)
    #expect(LogTime.date(in: line) == Calendar(identifier: .gregorian).date(from: parts))
  }

  @Test func aTimeInUniversalTimeIsMovedAndALineWithoutOneHasNone() throws {
    let universal = try #require(
      LogTime.date(in: "2026-12-15T03:24:33.030250Z 0 [System] [MY-015015] [Server] start."))
    #expect(Calendar(identifier: .gregorian).dateComponents(in: .gmt, from: universal).hour == 3)
    #expect(LogTime.date(in: "PHP Fatal error:  Uncaught Exception in /site/index.php:3") == nil)
  }
}
