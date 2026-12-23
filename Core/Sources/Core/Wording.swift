import Foundation

public enum Wording {
  @TaskLocal public static var isPlain = false
}

// note: the plain answer names a table that does not exist, so the text comes back as written
// in the code, in English, whatever language the window is in.
public func localized(_ text: String.LocalizationValue) -> String {
  Wording.isPlain
    ? String(localized: text, table: "Plain", locale: Locale(identifier: "en"))
    : String(localized: text)
}
