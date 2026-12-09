import FamilyControls
import Foundation
import ManagedSettings
import SwiftUI

@available(iOS 16.0, *)
@MainActor
struct ScreenTimeView: View {
  private let onDone: () -> Void

  @Environment(\.scenePhase) private var scenePhase
  @State private var snapshot: ScreenTimeController.Snapshot?
  @State private var error: String?
  @State private var requestingAccess = false
  @State private var pickingApps = false
  @State private var editingRule: ScreenTimeRule?
  private let controller = ScreenTimeController.shared

  init(onDone: @escaping () -> Void) {
    self.onDone = onDone
  }

  private var rules: [ScreenTimeRule] { snapshot?.state.rules ?? [] }
  private var authorized: Bool { snapshot?.authorized == true }
  private var running: Bool { snapshot?.running == true }

  var body: some View {
    NavigationStack {
      List {
        if authorized {
          Section {
            Toggle(isOn: Binding(get: { running }, set: { enabled in
              run { try controller.setEnabled(enabled) }
            })) {
              Label("Hard Mode", systemImage: "lock.shield")
            }
            .disabled(rules.isEmpty)
          } footer: {
            Text("When an app reaches its daily limit, Screen Time shields it. Return to FOCOUS to pause protection or change its limit.")
          }
          Section {
            Button {
              pickingApps = true
            } label: {
              Label("Choose apps", systemImage: "plus")
            }
            if rules.isEmpty {
              Text("Choose the apps you want to limit.")
                .foregroundStyle(.secondary)
            }
            ForEach(rules) { rule in
              Button {
                editingRule = rule
              } label: {
                VStack(alignment: .leading, spacing: 4) {
                  Label(rule.application)
                    .foregroundStyle(.primary)
                  Text(ruleDetail(rule))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
              }
              .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button("Remove limit", role: .destructive) {
                  run { try controller.remove(rule.id) }
                }
              }
            }
          } header: {
            Text("Daily app limits")
          } footer: {
            if #available(iOS 17.4, *) {
              Text("Each app has its own budget. Daily budgets reset at midnight.")
            } else {
              Text("Daily budgets reset at midnight. On this iOS version, counting begins when protection starts or a monitored limit changes.")
            }
          }
        } else {
          Section {
            Text("Allow FOCOUS to use Screen Time. Apple’s picker lets you choose which apps FOCOUS can limit.")
              .foregroundStyle(.secondary)
            Button {
              requestingAccess = true
              Task {
                defer { requestingAccess = false }
                do {
                  snapshot = try await controller.authorize()
                  error = nil
                } catch {
                  self.error = error.localizedDescription
                }
              }
            } label: {
              Label("Allow Screen Time access", systemImage: "hourglass")
            }
            .disabled(requestingAccess)
          } header: {
            Text("Screen Time access")
          }
        }
        if let error = error {
          Section {
            Text(error)
              .foregroundStyle(.secondary)
            Button("Refresh status") { reload() }
          }
        }
      }
      .navigationTitle("App limits")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done", action: onDone)
        }
      }
      .sheet(isPresented: $pickingApps) {
        AppSelectionSheet(applications: Set(rules.map(\.application))) { applications in
          run { try controller.setApplications(applications) }
        }
      }
      .sheet(item: $editingRule) { rule in
        DailyBudgetSheet(rule: rule) { minutes in
          run { try controller.setMinutes(minutes, for: rule.id) }
        }
      }
      .onAppear { reload() }
      .onChange(of: scenePhase) { phase in
        if phase == .active && !requestingAccess { reload() }
      }
    }
    .tint(Color(red: 0.84, green: 0.96, blue: 0.46))
    .preferredColorScheme(.dark)
  }

  private func ruleDetail(_ rule: ScreenTimeRule) -> String {
    let time = "\(rule.minutes) min / day"
    return running && snapshot?.state.reached.contains(rule.id) == true ? "\(time) · Shielded" : time
  }

  private func reload() {
    run { try controller.snapshot() }
  }

  @discardableResult
  private func run(_ action: () throws -> ScreenTimeController.Snapshot) -> Bool {
    do {
      snapshot = try action()
      error = nil
      return true
    } catch {
      self.error = error.localizedDescription
      return false
    }
  }
}

@available(iOS 16.0, *)
private struct AppSelectionSheet: View {
  @Environment(\.dismiss) private var dismiss
  @State private var selection: FamilyActivitySelection
  @State private var failed = false
  let onSave: (Set<ApplicationToken>) -> Bool

  init(applications: Set<ApplicationToken>, onSave: @escaping (Set<ApplicationToken>) -> Bool) {
    var initial = FamilyActivitySelection(includeEntireCategory: false)
    initial.applicationTokens = applications
    _selection = State(initialValue: initial)
    self.onSave = onSave
  }

  private var appsOnly: Bool {
    selection.categoryTokens.isEmpty && selection.webDomainTokens.isEmpty
  }

  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        Text(appsOnly
          ? "Expand a category to pick individual apps. Each app gets its own daily budget."
          : "Deselect categories and websites, then expand a category to choose individual apps.")
          .font(.footnote)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding()
        if failed {
          Text("The selection could not be saved. Try again or check the status in App limits.")
            .font(.footnote)
            .padding(.horizontal)
        }
        FamilyActivityPicker(selection: $selection)
      }
      .navigationTitle("Choose apps")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save apps") {
            if onSave(selection.applicationTokens) {
              dismiss()
            } else {
              failed = true
            }
          }
          .disabled(!appsOnly)
        }
      }
    }
  }
}

@available(iOS 16.0, *)
private struct DailyBudgetSheet: View {
  @Environment(\.dismiss) private var dismiss
  @State private var minutes: String
  @State private var failed = false
  let rule: ScreenTimeRule
  let onSave: (Int) -> Bool

  init(rule: ScreenTimeRule, onSave: @escaping (Int) -> Bool) {
    self.rule = rule
    self.onSave = onSave
    _minutes = State(initialValue: String(rule.minutes))
  }

  private var value: Int? {
    guard let number = Int(minutes.trimmingCharacters(in: .whitespaces)),
          (1...720).contains(number) else { return nil }
    return number
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          Label(rule.application)
          TextField("Minutes per day", text: $minutes)
            .keyboardType(.numberPad)
          HStack {
            ForEach([15, 30, 60], id: \.self) { preset in
              Button("\(preset) min") { minutes = String(preset) }
                .buttonStyle(.borderless)
                .frame(maxWidth: .infinity)
            }
          }
        } footer: {
          Text(failed ? "The limit could not be saved. Check Screen Time access and try again." : "1 to 720 minutes per day.")
        }
      }
      .navigationTitle("Daily limit")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save limit") {
            guard let value = value else { return }
            if onSave(value) {
              dismiss()
            } else {
              failed = true
            }
          }
          .disabled(value == nil)
        }
      }
    }
  }
}
