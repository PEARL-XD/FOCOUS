import FamilyControls
import Foundation
import ManagedSettings
import SwiftUI
import UserNotifications

@available(iOS 16.0, *)
@MainActor
struct ScreenTimeView: View {
  private let onDone: (Bool) -> Void
  private let onNotifications: (@escaping () -> Void) -> Void

  @Environment(\.scenePhase) private var scenePhase
  @State private var snapshot: ScreenTimeController.Snapshot?
  @State private var error: String?
  @State private var requestingAccess = false
  @State private var pickingApps = false
  @State private var editingRule: ScreenTimeRule?
  @State private var editingBudget: ScreenTimeBudget?
  @State private var editingBlock: ScreenTimeBlock?
  @State private var practicedLimit = false
  @State private var notificationsAllowed = false
  private let controller = ScreenTimeController.shared

  init(onNotifications: @escaping (@escaping () -> Void) -> Void, onDone: @escaping (Bool) -> Void) {
    self.onNotifications = onNotifications
    self.onDone = onDone
  }

  private var rules: [ScreenTimeRule] { snapshot?.state.rules ?? [] }
  private var authorized: Bool { snapshot?.authorized == true }
  private var running: Bool { snapshot?.running == true }
  private var settings: ScreenTimeOptions { snapshot?.state.settings ?? ScreenTimeOptions() }

  var body: some View {
    NavigationStack {
      List {
        if snapshot == nil && error == nil {
          ProgressView("Loading Screen Time")
        } else if authorized {
          Section {
            Button {
              run { try controller.toggleProtection() }
            } label: {
              Label(snapshot?.state.pauseAt != nil ? "Cancel pause" :
                running ? "Pause protection" : "Start protection", systemImage: "lock.shield")
            }
            .disabled(rules.isEmpty)
            if let deadline = snapshot?.state.pauseAt {
              TimelineView(.periodic(from: .now, by: 1)) { context in
                let seconds = max(0, Int(ceil(deadline.timeIntervalSince(context.date))))
                Text("Protection pauses in \(seconds) s.")
                  .monospacedDigit()
              }
            }
            Picker("Pause delay", selection: Binding(get: { settings.pauseDelay }, set: { seconds in
              run { try controller.changePauseDelay(seconds) }
            })) {
              Text("Off").tag(0)
              Text("15 seconds").tag(15)
              Text("30 seconds").tag(30)
              Text("1 minute").tag(60)
              Text("5 minutes").tag(300)
            }
          } footer: {
            Text("Keep FOCOUS open for the countdown. If you leave, the pause takes effect when FOCOUS or Screen Time next runs.")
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
            if !notificationsAllowed && rules.contains(where: { $0.effectiveMode == .reminder }) {
              Button("Allow limit notifications") {
                onNotifications { reload() }
              }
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
              Text("Daily limits reset at midnight. Reminder mode sends a notification when the limit is reached. Hard Mode shields the app.")
            } else {
              Text("Daily budgets reset at midnight. On this iOS version, counting begins when protection starts or a monitored limit changes.")
            }
          }
          Section("Shared budgets") {
            ForEach(settings.budgets) { budget in
              Button {
                editingBudget = budget
              } label: {
                VStack(alignment: .leading) {
                  Text(budget.name)
                  Text("\(budget.minutes) min shared by \(budget.apps.count) apps")
                    .font(.caption).foregroundStyle(.secondary)
                }
              }
              .swipeActions(allowsFullSwipe: false) {
                Button("Delete", role: .destructive) { run { try controller.removeBudget(budget.id) } }
              }
            }
            Button { editingBudget = ScreenTimeBudget(name: "") } label: {
              Label("Add shared budget", systemImage: "plus")
            }
            .disabled(rules.count < 2)
          }
          Section {
            ForEach(settings.blocks) { block in
              Button {
                editingBlock = block
              } label: {
                VStack(alignment: .leading) {
                  Text(block.name)
                  Text("\(timeLabel(block.start)) – \(timeLabel(block.end)) · \(block.days.count) days")
                    .font(.caption).foregroundStyle(.secondary)
                }
              }
              .swipeActions(allowsFullSwipe: false) {
                Button("Delete", role: .destructive) { run { try controller.removeBlock(block.id) } }
              }
            }
            Button { editingBlock = ScreenTimeBlock(name: "") } label: {
              Label("Add focus block", systemImage: "plus")
            }
            .disabled(rules.isEmpty)
          } header: {
            Text("Scheduled focus blocks")
          } footer: {
            Text("A focus block shields its chosen apps even when they still have time left in their daily budget.")
          }
        } else {
          Section {
            Text(rules.isEmpty
              ? "Allow FOCOUS to use Screen Time. Apple’s picker lets you choose which apps FOCOUS can limit."
              : "Your limits are saved. Restore Screen Time access to manage them.")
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
          Button("Done") { onDone(practicedLimit) }
        }
      }
      .sheet(isPresented: $pickingApps) {
        AppSelectionSheet(applications: Set(rules.map(\.application))) { applications in
          let added = applications.subtracting(rules.map(\.application))
          let saved = run { try controller.setApplications(applications) }
          practicedLimit = practicedLimit || (saved && !added.isEmpty)
          return saved
        }
      }
      .sheet(item: $editingRule) { rule in
        DailyBudgetSheet(rule: rule) { updated in
          let saved = run { try controller.setRule(updated) }
          practicedLimit = practicedLimit || saved
          return saved
        }
      }
      .sheet(item: $editingBudget) { budget in
        let unavailable = settings.budgets.filter { $0.id != budget.id }.reduce(into: Set<UUID>()) {
          $0.formUnion($1.apps)
        }
        SharedBudgetSheet(budget: budget, rules: rules.filter { !unavailable.contains($0.id) }) {
          run { try controller.saveBudget($0) }
        }
      }
      .sheet(item: $editingBlock) { block in
        FocusBlockSheet(block: block, rules: rules) { run { try controller.saveBlock($0) } }
      }
      .task { await restore() }
      .task(id: snapshot?.state.pauseAt) {
        guard let deadline = snapshot?.state.pauseAt else { return }
        do {
          try await Task.sleep(nanoseconds: UInt64(max(0, deadline.timeIntervalSinceNow) * 1_000_000_000))
        } catch { return }
        run { try controller.snapshot() }
      }
      .onChange(of: scenePhase) { phase in
        if phase == .active && !requestingAccess { reload() }
      }
    }
    .tint(Color(red: 0.84, green: 0.96, blue: 0.46))
    .preferredColorScheme(.dark)
  }

  private func ruleDetail(_ rule: ScreenTimeRule) -> String {
    let time = rule.weekendMinutes.map { "\(rule.minutes) min weekdays · \($0) min weekends" }
      ?? "\(rule.minutes) min / day"
    let mode = rule.effectiveMode == .hard ? "Hard Mode" : "Reminder"
    let shielded = snapshot?.state.shieldedApps(at: Date()).contains(rule.application) == true
    return "\(time) · \(shielded ? "Shielded" : mode)"
  }

  private func reload() {
    Task { await restore() }
  }

  private func restore() async {
    do {
      snapshot = try await controller.restore()
      error = nil
    } catch {
      self.error = error.localizedDescription
    }
    let notices = await UNUserNotificationCenter.current().notificationSettings()
    notificationsAllowed = [.authorized, .provisional].contains(notices.authorizationStatus)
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
private func timeLabel(_ minute: Int) -> String {
  let date = Calendar.current.startOfDay(for: Date())
  return (Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: date)
    ?? date).formatted(date: .omitted, time: .shortened)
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
  @State var rule: ScreenTimeRule
  @State private var failed = false
  let onSave: (ScreenTimeRule) -> Bool

  init(rule: ScreenTimeRule, onSave: @escaping (ScreenTimeRule) -> Bool) {
    _rule = State(initialValue: rule)
    self.onSave = onSave
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          Label(rule.application)
          Picker("When the limit is reached", selection: Binding(
            get: { rule.effectiveMode }, set: { rule.mode = $0 }
          )) {
            Text("Hard Mode").tag(ScreenTimeMode.hard)
            Text("Reminder").tag(ScreenTimeMode.reminder)
          }
        }
        BudgetFields(minutes: $rule.minutes, weekend: $rule.weekendMinutes)
        if failed { saveError }
      }
      .navigationTitle("Daily limit")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save limit") {
            if onSave(rule) { dismiss() } else { failed = true }
          }
        }
      }
    }
  }
}

@available(iOS 16.0, *)
private struct SharedBudgetSheet: View {
  @Environment(\.dismiss) private var dismiss
  @State var budget: ScreenTimeBudget
  @State private var failed = false
  let rules: [ScreenTimeRule]
  let onSave: (ScreenTimeBudget) -> Bool

  init(budget: ScreenTimeBudget, rules: [ScreenTimeRule], onSave: @escaping (ScreenTimeBudget) -> Bool) {
    _budget = State(initialValue: budget)
    self.rules = rules
    self.onSave = onSave
  }

  var body: some View {
    NavigationStack {
      Form {
        TextField("Name, e.g. Social apps", text: $budget.name)
        BudgetFields(minutes: $budget.minutes, weekend: $budget.weekendMinutes)
        Section {
          RuleMembers(rules: rules, selected: $budget.apps)
        } header: {
          Text("Apps in this budget")
        } footer: {
          Text("These apps share one clock. When it runs out, each app follows its own Hard Mode or Reminder setting.")
        }
        if failed { saveError }
      }
      .navigationTitle("Shared app budget")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save budget") {
            if onSave(budget) { dismiss() } else { failed = true }
          }
          .disabled(budget.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || budget.apps.count < 2)
        }
      }
    }
  }
}

@available(iOS 16.0, *)
private struct FocusBlockSheet: View {
  @Environment(\.dismiss) private var dismiss
  @State var block: ScreenTimeBlock
  @State private var failed = false
  let rules: [ScreenTimeRule]
  let onSave: (ScreenTimeBlock) -> Bool

  init(block: ScreenTimeBlock, rules: [ScreenTimeRule], onSave: @escaping (ScreenTimeBlock) -> Bool) {
    _block = State(initialValue: block)
    self.rules = rules
    self.onSave = onSave
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("Name, e.g. Deep work", text: $block.name)
          DatePicker("Start", selection: time($block.start), displayedComponents: .hourAndMinute)
          DatePicker("End", selection: time($block.end), displayedComponents: .hourAndMinute)
        } footer: {
          Text("Choose a block of at least 15 minutes. An earlier end time means the block ends the next day.")
        }
        Section("Starts on") {
          ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { day in
            Toggle(Calendar.current.weekdaySymbols[day - 1], isOn: membership(day, in: $block.days))
          }
        }
        Section("Apps to shield") {
          RuleMembers(rules: rules, selected: $block.apps)
        }
        if failed { saveError }
      }
      .navigationTitle("Focus block")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save block") {
            if onSave(block) { dismiss() } else { failed = true }
          }
          .disabled(block.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            block.apps.isEmpty || block.days.isEmpty || block.duration < 15)
        }
      }
    }
  }

  private func time(_ minutes: Binding<Int>) -> Binding<Date> {
    Binding(get: {
      let calendar = Calendar.current
      // Use an ordinary date so a daylight-saving transition today doesn't affect the editor.
      let day = calendar.date(from: DateComponents(year: 2001, month: 1, day: 15)) ?? Date()
      return calendar.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60,
                           second: 0, of: day) ?? day
    }, set: { date in
      let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
      minutes.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    })
  }
}

@available(iOS 16.0, *)
private struct BudgetFields: View {
  @Binding var minutes: Int
  @Binding var weekend: Int?

  var body: some View {
    Section {
      Stepper("\(weekend == nil ? "Every day" : "Weekdays"): \(minutes) min", value: $minutes, in: 1...720)
      Toggle("Different weekend limit", isOn: Binding(
        get: { weekend != nil }, set: { weekend = $0 ? minutes : nil }
      ))
      if let weekend {
        Stepper("Weekends: \(weekend) min", value: Binding(
          get: { self.weekend ?? minutes }, set: { self.weekend = $0 }
        ), in: 1...720)
      }
      HStack {
        ForEach([15, 30, 60], id: \.self) { preset in
          Button("\(preset) min") { minutes = preset }
            .buttonStyle(.borderless).frame(maxWidth: .infinity)
        }
      }
    }
  }
}

@available(iOS 16.0, *)
private struct RuleMembers: View {
  let rules: [ScreenTimeRule]
  @Binding var selected: Set<UUID>

  var body: some View {
    ForEach(rules) { rule in
      Toggle(isOn: membership(rule.id, in: $selected)) { Label(rule.application) }
    }
  }
}

private func membership<Value: Hashable>(_ value: Value, in selection: Binding<Set<Value>>) -> Binding<Bool> {
  Binding(get: { selection.wrappedValue.contains(value) }, set: { included in
    if included { selection.wrappedValue.insert(value) } else { selection.wrappedValue.remove(value) }
  })
}

@available(iOS 16.0, *)
private var saveError: some View {
  Text("Could not save this change. Check the message on the App limits screen.")
    .font(.footnote).foregroundStyle(.secondary)
}
