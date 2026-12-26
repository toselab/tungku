import Foundation

public struct ToolFailure: LocalizedError, Equatable {
  public let tool: String
  public let status: Int32
  public let output: String

  public var errorDescription: String? {
    let said = output.trimmingCharacters(in: .whitespacesAndNewlines)
    return localized("\(tool) failed (\(String(status))): \(said)")
  }
}

public enum Tool {
  @discardableResult
  public static func run(
    _ executable: String, _ arguments: [String], in directory: URL? = nil,
    environment: [String: String]? = nil
  ) throws -> String {
    let process = Process()
    process.currentDirectoryURL = directory
    if let environment { process.environment = environment }
    let output = Pipe()
    process.executableURL = URL(filePath: executable)
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = output
    process.standardError = output
    try process.run()
    let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      throw ToolFailure(
        tool: process.executableURL?.lastPathComponent ?? executable,
        status: process.terminationStatus, output: text)
    }
    return text
  }
}
