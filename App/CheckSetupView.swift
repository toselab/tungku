import Core
import SwiftUI

struct CheckSetupView: View {
  let model: AppModel

  var body: some View {
    Form {
      SetupChecks(model: model)
    }
    .formStyle(.grouped)
    .task(id: model.webService?.isRunning) { await model.checkSetup() }
  }
}

struct SetupChecks: View {
  let model: AppModel
  var showsFailedOnly = false

  private func canAllow(_ check: SetupCheck) -> Bool {
    check.title == Notices.checkTitle && model.noticePermission == .notAsked
  }

  private func canTrust(_ check: SetupCheck) -> Bool {
    !check.passed && check.title == Setup.certificateTitle
  }

  var body: some View {
    Section {
      ForEach(model.setupChecks.filter { !showsFailedOnly || $0.needsAttention }) { check in
        LabeledContent {
          Text(check.state)
          if canAllow(check) {
            Button("Allow…") {
              Task { await model.allowNotices() }
            }
          }
          if canTrust(check) {
            Button("Trust…") {
              Task {
                await model.trustCertificate()
                await model.checkSetup()
              }
            }
          }
        } label: {
          Label {
            Text(check.title)
          } icon: {
            Image(
              systemName: check.passed
                ? "checkmark.circle.fill"
                : check.isOptional ? "minus.circle.fill" : "exclamationmark.triangle.fill"
            )
            .foregroundStyle(
              check.passed ? Color.green : check.isOptional ? Color.secondary : Color.orange)
          }
          Text(
            canTrust(check)
              ? localized("Takes one Touch ID or password prompt.")
              : canAllow(check)
                ? localized("To hear of a server that stopped while the window is closed.")
                : check.detail
          )
          .textSelection(.enabled)
        }
      }
      if showsFailedOnly {
        LabeledContent {
          CheckSetupButton(model: model)
        } label: {
          Text("What this Mac needs for the sites to work")
          Text(
            """
            Ports, the HTTPS certificate, site names, the commands in Terminal and \
            notifications.
            """)
        }
      }
    } header: {
      HStack {
        Text(summary)
        Spacer()
        if model.isCheckingSetup { ProgressView().controlSize(.small) }
        Button("Check Again") {
          Task { await model.checkSetup() }
        }
        .disabled(model.isCheckingSetup)
      }
    } footer: {
      if !showsFailedOnly {
        Text("The same checks run in Terminal: \(appName.lowercased()) check")
      }
    }
  }

  var summary: String {
    if model.setupChecks.isEmpty { return localized("Checking…") }
    let failed = model.setupChecks.filter(\.needsAttention).count
    let unused = model.setupChecks.filter { !$0.passed && $0.isOptional }.count
    return switch failed {
    case 0 where unused > 0: localized("Nothing needs attention; \(unused) optional not set up")
    case 0: localized("All \(model.setupChecks.count) checks passed")
    case 1: localized("1 check needs attention")
    default: localized("\(failed) checks need attention")
    }
  }
}

struct CheckSetupButton: View {
  let model: AppModel
  @Environment(\.openSettings) private var openSettings

  var body: some View {
    Button("Check Setup…") {
      model.settingsTab = .checkSetup
      openSettings()
      NSApp.activate()
    }
  }
}
