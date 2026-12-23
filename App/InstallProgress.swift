import SwiftUI

struct InstallProgress: View {
  let model: AppModel
  let ids: [String]

  var body: some View {
    let told = ids.compactMap { model.downloads[$0] }
    let received = told.map(\.received).reduce(0, +)
    let whole = told.map(\.of).reduce(0, +)
    let amount = { (bytes: Int64) in bytes.formatted(.byteCount(style: .file)) }
    if received == 0 {
      ProgressView().controlSize(.small)
    } else {
      HStack(spacing: 8) {
        if whole >= received {
          ProgressView(value: Double(received), total: Double(whole)).frame(width: 64)
        } else {
          ProgressView().controlSize(.small)
        }
        Text(
          verbatim: whole >= received
            ? "\(amount(received)) / \(amount(whole))" : amount(received)
        )
        .font(.callout).monospacedDigit().foregroundStyle(.secondary)
      }
    }
  }
}
