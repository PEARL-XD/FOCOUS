import FamilyControls
import DeviceActivity
import Flutter
import Foundation
import ManagedSettings
import SwiftUI
import UIKit
import UserNotifications

@available(iOS 16.0, *)
@MainActor
struct ScreenTimeView: View {
  private enum Page: Hashable { case advanced }
  private let onDone: (Bool) -> Void
  private let onNotifications: (@escaping () -> Void) -> Void
  private let showsUsageOnOpen: Bool

  @Environment(\.scenePhase) private var scenePhase
  @State private var snapshot: ScreenTimeController.Snapshot?
  @State private var path: [Page]
  @State private var error: String?
  @State private var requestingAccess = false
  @State private var pickingApps = false
  @State private var editingRule: ScreenTimeRule?
  @State private var editingBudget: ScreenTimeBudget?
  @State private var editingBlock: ScreenTimeBlock?
  @State private var startingQuickFocus = false
  @State private var choosingTaskApps = false
  @State private var ruleChange: (deadline: Date, apply: () -> Void)?
  @State private var showingUsage = false
  @State private var openedRequestedUsage = false
  @State private var practicedLimit = false
  @State private var notificationsAllowed = false
  @State private var changingTimer = false
  @State private var timerMessage: String?
  private let controller = ScreenTimeController.shared

  init(onNotifications: @escaping (@escaping () -> Void) -> Void, showsUsageOnOpen: Bool = false,
       showsAdvancedOnOpen: Bool = false,
       onDone: @escaping (Bool) -> Void) {
    self.onNotifications = onNotifications
    self.showsUsageOnOpen = showsUsageOnOpen
    self.onDone = onDone
    _path = State(initialValue: showsAdvancedOnOpen ? [.advanced] : [])
  }

  private var rules: [ScreenTimeRule] { snapshot?.state.rules ?? [] }
  private var authorized: Bool { snapshot?.authorized == true }
  private var running: Bool { snapshot?.running == true }
  private var settings: ScreenTimeOptions { snapshot?.state.settings ?? ScreenTimeOptions() }

  var body: some View {
    NavigationStack(path: $path) {
      List {
        if snapshot == nil && error == nil {
          ProgressView("Loading Screen Time")
        } else if authorized {
          protectionSection
          NavigationLink(value: Page.advanced) {
            VStack(alignment: .leading, spacing: 4) {
              Label("Advanced protection", systemImage: "slider.horizontal.3")
              Text("Opening pause, shared budgets, scheduled blocks and task locks")
                .font(.caption).foregroundStyle(.secondary)
            }
          }
          appLimitsSection
          focusNowSection
          Button { showingUsage = true } label: {
            Label("Usage report", systemImage: "chart.bar.xaxis")
          }
          .disabled(rules.isEmpty)
        } else {
          accessSection
        }
        errorSection
      }
      .navigationTitle("App limits")
      .navigationBarTitleDisplayMode(.inline)
      .navigationDestination(for: Page.self) { _ in advancedPage }
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { onDone(practicedLimit) }
        }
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
      DailyBudgetSheet(rule: rule, defaultMode: snapshot?.state.defaultMode ?? .hard) { updated in
        let saved = run { try controller.setRule(updated) }
        practicedLimit = practicedLimit || saved
        return saved
      }
    }
    .sheet(isPresented: $showingUsage) {
      ProtectedUsageView(applications: Set(rules.map(\.application)),
                         initialDays: showsUsageOnOpen ? 14 : 0)
    }
    .sheet(item: $editingBudget) { budget in
      let unavailable = settings.budgets.filter { $0.id != budget.id }.reduce(into: Set<UUID>()) {
        $0.formUnion($1.apps)
      }
      SharedBudgetSheet(budget: budget, rules: rules.filter { !unavailable.contains($0.id) }) { edited in
        run { try controller.saveBudget(edited) }
      }
    }
    .sheet(item: $editingBlock) { block in
      FocusBlockSheet(block: block, rules: rules) { edited in
        let saved = run { try controller.saveBlock(edited) }
        return saved ? nil : (error ?? "Could not save the focus block.")
      }
    }
    .sheet(isPresented: $startingQuickFocus) {
      QuickFocusSheet(rules: rules) { minutes, apps in
        let started = run { try controller.startQuickFocus(minutes: minutes, apps: apps) }
        return started ? nil : (error ?? "Could not start the focus block.")
      }
    }
    .sheet(isPresented: $choosingTaskApps) {
      TaskLockAppsSheet(rules: rules, selected: snapshot?.state.taskLockApps ?? []) { apps in
        run { try controller.changeTaskLockApps(apps) }
      }
    }
    .task { await restore() }
    .task(id: nextDeadline) {
      guard let deadline = nextDeadline else { return }
      do {
        try await Task.sleep(nanoseconds: UInt64(max(0, deadline.timeIntervalSinceNow) * 1_000_000_000))
      } catch { return }
      run { try controller.snapshot() }
    }
    .onChange(of: scenePhase) { phase in
      if phase == .active && !requestingAccess { reload() }
    }
    .allowsHitTesting(ruleChange == nil)
    .accessibilityHidden(ruleChange != nil)
    .overlay {
      if let pending = ruleChange {
        ZStack {
          Color.black.opacity(0.64).ignoresSafeArea()
          TimelineView(.periodic(from: .now, by: 0.25)) { context in
            let seconds = max(0, Int(ceil(pending.deadline.timeIntervalSince(context.date))))
            VStack(alignment: .leading, spacing: 16) {
              Text("Change active protection?").font(.title3.bold())
              Text(seconds > 0 ? "Your current rules stay active. You can continue in \(seconds) s."
                   : "Your current rules stay active until you confirm.")
              HStack {
                Button("Cancel") { ruleChange = nil }
                Spacer()
                Button("Continue") {
                  ruleChange = nil
                  pending.apply()
                }.buttonStyle(.borderedProminent).disabled(seconds > 0)
              }
            }
            .padding(20).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            .padding(24)
          }
        }
      }
    }
    .tint(Color(red: 0.84, green: 0.96, blue: 0.46))
    .preferredColorScheme(.dark)
  }

  private var nextDeadline: Date? {
    [snapshot?.state.pauseAt, snapshot?.state.quickFocus?.until, snapshot?.state.usageVisit?.end].compactMap { $0 }.min()
  }

  private func confirmRuleChange(_ apply: @escaping () -> Void) {
    let hasHardRules = snapshot?.hasHardRules == true
    guard running && hasHardRules && settings.pauseDelay > 0 else { apply(); return }
    ruleChange = (Date().addingTimeInterval(Double(settings.pauseDelay)), apply)
  }

  private var protectionSection: some View {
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
    } header: {
      Text("Protection")
    } footer: {
      Text(rules.isEmpty
        ? "Choose at least one app before starting protection."
        : "Start protection to apply your saved app limits and locks. Pausing keeps your rules saved.")
    }
  }

  private var advancedPage: some View {
    List {
      if snapshot == nil && error == nil {
        ProgressView("Loading Screen Time")
      } else if authorized {
        openingPauseSection
        ruleDefaultsSection
        sharedBudgetsSection
        scheduledBlocksSection
        taskAppsSection
        openingRemindersSection
        if #available(iOS 17.4, *), running, !rules.isEmpty {
          usageTimerSection
        }
      } else {
        accessSection
      }
      errorSection
    }
    .navigationTitle("Advanced protection")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("Done") { onDone(practicedLimit) }
      }
    }
  }

  @ViewBuilder
  private var errorSection: some View {
    if let error {
      Section {
        Text(error).foregroundStyle(.secondary)
        Button("Refresh status") { reload() }
      }
    }
  }

  private var openingPauseSection: some View {
    Section {
      if rules.isEmpty {
        Text("Choose apps in App limits first.").foregroundStyle(.secondary)
      }
      ForEach(rules) { rule in
        Toggle(isOn: Binding(get: {
          rules.first { $0.id == rule.id }?.openingPause == true
        }, set: { enabled in
          confirmRuleChange { run { try controller.setOpeningPause(enabled, for: rule.id) } }
        })) {
          Label(rule.application)
        }
      }
    } header: {
      Text("Opening pause")
    } footer: {
      Text("Once a step is due, opening a selected app lets you choose to start it or use the app for two minutes. Daily limits and other locks still apply.")
      if #unavailable(iOS 26.5) {
        Text("If notifications are off, open FOCOUS after tapping Start my next step.")
      }
    }
  }

  private var ruleDefaultsSection: some View {
    Section {
      Picker("Delay before pausing or editing", selection: Binding(get: { settings.pauseDelay }, set: { seconds in
        if seconds != settings.pauseDelay {
          confirmRuleChange { run { try controller.changePauseDelay(seconds) } }
        }
      })) {
        Text("Off").tag(0)
        Text("15 seconds").tag(15)
        Text("30 seconds").tag(30)
        Text("1 minute").tag(60)
        Text("5 minutes").tag(300)
      }
      Picker("Default app mode", selection: Binding(get: { settings.defaultMode ?? .hard }, set: { mode in
        if mode != (settings.defaultMode ?? .hard) {
          confirmRuleChange { run { try controller.changeDefaultMode(mode) } }
        }
      })) {
        Text("Hard Mode").tag(ScreenTimeMode.hard)
        Text("Reminder").tag(ScreenTimeMode.reminder)
      }
    } header: {
      Text("Rule defaults")
    } footer: {
      Text("Hard Mode blocks an app at its limit, even on a day with no steps. If you have no unfinished steps due today or earlier, you can take one five-minute extension that day. Reminder sends an alert and lets you keep using the app. The delay gives you time to reconsider before pausing or changing active hard rules.")
    }
  }

  @available(iOS 17.4, *)
  private var usageTimerSection: some View {
    Section {
      if let visit = snapshot?.state.usageVisit,
         let rule = rules.first(where: { $0.id == visit.ruleID }) {
        Label(rule.application)
        HStack {
          Text("Elapsed")
          Text(timerInterval: visit.start...visit.end, countsDown: false)
            .monospacedDigit().multilineTextAlignment(.trailing)
        }
        if let reading = snapshot?.state.usageReading(for: rule, at: Date()) {
          Text(reading.summary).font(.caption)
          if visit.minutes > 0 {
            Text("\(visit.minutes)+ min in app since starting").font(.caption)
          }
        }
        Button("Stop timer") { changeTimer(rule.id, start: false) }
      } else {
        DisclosureGroup {
          ForEach(rules) { rule in
            Button { changeTimer(rule.id, start: true) } label: { Label(rule.application) }
          }
        } label: {
          Label("Start an app timer", systemImage: "timer")
        }
      }
      if let timerMessage { Text(timerMessage).font(.caption) }
    } header: {
      Text("Live usage timer")
    } footer: {
      Text("Start here, then open the app. The clock shows elapsed time. Screen Time updates usage and reminders only as you use that app. Stop here or let the timer end after eight hours or at midnight, whichever comes first.")
    }
    .disabled(changingTimer)
  }

  @available(iOS 17.4, *)
  private func changeTimer(_ id: UUID, start: Bool) {
    changingTimer = true
    timerMessage = nil
    Task {
      defer { changingTimer = false }
      do {
        if start {
          timerMessage = try await ProtectedUsageTimer.start(id: id, manual: true)
        } else {
          try controller.stopUsageVisit(for: id)
          await ScreenTimeStorage.syncUsageActivity()
        }
        await restore()
      } catch {
        timerMessage = error.localizedDescription
      }
    }
  }

  private var appLimitsSection: some View {
    let plan = ScreenTimeStorage.plan()
    return Section {
      Button {
        confirmRuleChange { pickingApps = true }
      } label: {
        Label("Choose apps", systemImage: "plus")
      }
      if rules.isEmpty {
        Text("Choose the apps you want to limit.")
          .foregroundStyle(.secondary)
      }
      if !notificationsAllowed && !rules.isEmpty {
        Button("Allow limit notifications") {
          onNotifications { reload() }
        }
      }
      ForEach(rules) { rule in
        Button {
          confirmRuleChange { editingRule = rule }
        } label: {
          VStack(alignment: .leading, spacing: 4) {
            Label(rule.application)
              .foregroundStyle(.primary)
            Text(ruleDetail(rule, plan: plan))
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
          Button("Remove limit", role: .destructive) {
            confirmRuleChange { run { try controller.remove(rule.id) } }
          }
        }
      }
    } header: {
      Text("Daily app limits")
    } footer: {
      if #available(iOS 17.4, *) {
        Text("Tap an app to change its daily limit. Limits reset at midnight. An app can also be blocked by a shared budget, focus block or task lock.")
      } else {
        Text("Daily budgets reset at midnight. On this iOS version, counting begins when protection starts or a monitored limit changes.")
      }
    }
  }

  private var sharedBudgetsSection: some View {
    Section {
      ForEach(settings.budgets) { budget in
        Button {
          confirmRuleChange { editingBudget = budget }
        } label: {
          VStack(alignment: .leading) {
            Text(budget.name)
            Text("\(budget.minutes) min shared by \(budget.apps.count) apps")
              .font(.caption).foregroundStyle(.secondary)
          }
        }
        .swipeActions(allowsFullSwipe: false) {
          Button("Delete", role: .destructive) {
            confirmRuleChange { run { try controller.removeBudget(budget.id) } }
          }
        }
      }
      Button { editingBudget = ScreenTimeBudget(name: "") } label: {
        Label("Add shared budget", systemImage: "plus")
      }
      .disabled(rules.count < 2)
    } header: {
      Text("Shared budgets")
    } footer: {
      Text("Give several apps one combined daily limit. Each app follows its own Hard Mode or Reminder setting when the budget runs out.")
    }
  }

  private var focusNowSection: some View {
    Section {
      if running, let quick = snapshot?.state.quickFocus {
        HStack {
          Text("Focus until") + Text(" ") + Text(quick.until, style: .time)
          Spacer()
          Button("End") { confirmRuleChange { run { try controller.endQuickFocus() } } }
            .buttonStyle(.borderless)
        }
      } else {
        Button { startingQuickFocus = true } label: {
          Label("Start focus block", systemImage: "play.fill")
        }.disabled(rules.isEmpty)
      }
    } header: {
      Text("Focus now")
    } footer: {
      Text("Start a timed session that blocks the apps you select.")
    }
  }

  private var scheduledBlocksSection: some View {
    Section {
      ForEach(settings.blocks) { block in
        Button {
          confirmRuleChange { editingBlock = block }
        } label: {
          VStack(alignment: .leading) {
            Text(block.name)
            Text(blockDetail(block))
              .font(.caption).foregroundStyle(.secondary)
          }
        }
        .swipeActions(allowsFullSwipe: false) {
          Button("Delete", role: .destructive) {
            confirmRuleChange { run { try controller.removeBlock(block.id) } }
          }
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
      if !settings.blocks.isEmpty {
        Text("To silence notifications while FOCOUS is closed, set up Quiet Focus in FOCOUS Settings. Create a Time of Day automation for each start time and its weekdays. Update it if you change the schedule.")
      }
    }
  }

  private var taskAppsSection: some View {
    Section {
      Button {
        confirmRuleChange { choosingTaskApps = true }
      } label: {
        Label("Choose apps for task locks", systemImage: "lock.rectangle")
      }
      .disabled(rules.isEmpty)
    } header: {
      Text("Finish the task first")
    } footer: {
      Text("Choose which apps to block when you lock a step from Focus. Mark the step done to lift that lock.")
    }
  }

  private var openingRemindersSection: some View {
    Section {
      DisclosureGroup("Set up in Shortcuts") {
        Text("Create an App automation for your selected apps. Choose Is Opened and Run Immediately, then add FOCOUS → Remind Me to Focus.")
      }
    } header: {
      Text("Reminders when apps open")
    } footer: {
      Text("Get a reminder to try five more minutes on a step you started and left unfinished.")
    }
  }

  private var accessSection: some View {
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
            showRequestedUsage()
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

  private func blockDetail(_ block: ScreenTimeBlock) -> String {
    let window = timeLabel(block.start) + " – " + timeLabel(block.end)
    let days = [2, 3, 4, 5, 6, 7, 1].filter { block.days.contains($0) }
      .map { Calendar.current.shortWeekdaySymbols[$0 - 1] }
    return "\(window) · \(days.joined(separator: ", "))"
  }

  private func ruleDetail(_ rule: ScreenTimeRule, plan: RecoveryPlan?) -> String {
    let time = rule.weekendMinutes.map { "\(rule.minutes) min weekdays · \($0) min weekends" }
      ?? "\(rule.minutes) min / day"
    let mode = rule.effectiveMode(settings.defaultMode ?? .hard) == .hard ? "Hard Mode" : "Reminder"
    let reason = snapshot?.state.shield(for: rule, plan: plan, at: Date())
    let status: String?
    if case .openingPause? = reason {
      status = "Opening pause ready"
    } else {
      status = reason.map { "Blocked · \($0.status)" }
    }
    return [time, mode, status].compactMap { $0 }.joined(separator: " · ")
  }

  private func reload() {
    Task { await restore() }
  }

  private func restore() async {
    do {
      snapshot = try await controller.restore()
      error = nil
      showRequestedUsage()
    } catch {
      self.error = error.localizedDescription
    }
    let notices = await UNUserNotificationCenter.current().notificationSettings()
    notificationsAllowed = [.authorized, .provisional].contains(notices.authorizationStatus)
  }

  private func showRequestedUsage() {
    if showsUsageOnOpen, !openedRequestedUsage, authorized, !rules.isEmpty {
      openedRequestedUsage = true
      showingUsage = true
    }
  }

  @discardableResult
  private func run(_ action: () throws -> ScreenTimeController.Snapshot) -> Bool {
    do {
      snapshot = try action()
      QuietFocusShortcut.sync()
      error = nil
      return true
    } catch {
      self.error = error.localizedDescription
      return false
    }
  }
}

@available(iOS 16.0, *)
private struct TaskLockAppsSheet: View {
  @Environment(\.dismiss) private var dismiss
  @State var selected: Set<UUID>
  @State private var failed = false
  let rules: [ScreenTimeRule]
  let onSave: (Set<UUID>) -> Bool

  init(rules: [ScreenTimeRule], selected: Set<UUID>, onSave: @escaping (Set<UUID>) -> Bool) {
    self.rules = rules
    _selected = State(initialValue: selected)
    self.onSave = onSave
  }

  var body: some View {
    NavigationStack {
      Form {
        Section("Apps to lock until your step is done") {
          RuleMembers(rules: rules, selected: $selected)
        }
        if failed { saveError }
      }
      .navigationTitle("Task lock apps")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            if onSave(selected) { dismiss() } else { failed = true }
          }
        }
      }
    }
  }
}

@available(iOS 16.0, *)
private struct QuickFocusSheet: View {
  @Environment(\.dismiss) private var dismiss
  @State private var minutes = 25
  @State private var apps: Set<UUID>
  @State private var error: String?
  let rules: [ScreenTimeRule]
  let onStart: (Int, Set<UUID>) -> String?

  init(rules: [ScreenTimeRule], onStart: @escaping (Int, Set<UUID>) -> String?) {
    self.rules = rules
    self.onStart = onStart
    _apps = State(initialValue: Set(rules.map(\.id)))
  }

  var body: some View {
    NavigationStack {
      Form {
        Picker("Duration", selection: $minutes) {
          ForEach([15, 25, 45, 60, 90], id: \.self) { Text("\($0) minutes").tag($0) }
        }
        Section("Apps to block") { RuleMembers(rules: rules, selected: $apps) }
        if let error { Text(error).font(.footnote).foregroundStyle(.secondary) }
      }
      .navigationTitle("Start a focus block")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Start") {
            error = onStart(minutes, apps)
            if error == nil { dismiss() }
          }.disabled(apps.isEmpty)
        }
      }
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
  let defaultMode: ScreenTimeMode

  init(rule: ScreenTimeRule, defaultMode: ScreenTimeMode, onSave: @escaping (ScreenTimeRule) -> Bool) {
    _rule = State(initialValue: rule)
    self.defaultMode = defaultMode
    self.onSave = onSave
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          Label(rule.application)
          Picker("When the limit is reached", selection: $rule.mode) {
            Text(defaultMode == .hard ? "Default (Hard Mode)" : "Default (Reminder)").tag(nil as ScreenTimeMode?)
            Text("Hard Mode").tag(ScreenTimeMode?.some(.hard))
            Text("Reminder").tag(ScreenTimeMode?.some(.reminder))
          }
        }
        BudgetFields(minutes: $rule.minutes, weekend: $rule.weekendMinutes)
        Section {
          TextField("Personal reminder (optional)", text: Binding(
            get: { rule.nudgeText ?? "" }, set: { rule.nudgeText = String($0.prefix(100)) }))
          Picker("Usage check-ins", selection: Binding(
            get: { rule.nudgeMinutes ?? 10 }, set: { rule.nudgeMinutes = $0 })) {
            Text("Off").tag(0)
            ForEach([5, 10, 15, 20, 30], id: \.self) { Text("Every \($0) minutes").tag($0) }
          }
          Toggle("Nudge after the first minute", isOn: Binding(
            get: { rule.earlyNudge != false }, set: { rule.earlyNudge = $0 }))
          Toggle("Firm wording", isOn: Binding(
            get: { rule.firmNudge == true }, set: { rule.firmNudge = $0 }))
        } footer: {
          Text("Screen Time counts total app use today. The first-minute nudge gives you an early chance to return to your next step.")
        }
        if #available(iOS 17.4, *) {
          Section {
            TextField("App name for Shortcuts", text: Binding(
              get: { rule.usageTimerName ?? "" }, set: { rule.usageTimerName = String($0.prefix(40)) }))
          } header: {
            Text("Live usage timer")
          } footer: {
            VStack(alignment: .leading, spacing: 4) {
              Text("Save a name and create two App automations in Shortcuts. For Is Opened, choose Start Protected App Timer. For Is Closed, choose Stop Protected App Timer. Select the same name and Run Immediately for both.")
              Text("For automatic start and stop, use these shortcuts. Both manual and automatic timers use your reminder interval above, including Off.")
            }
          }
        }
        if failed { saveError }
      }
      .navigationTitle("Daily limit")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save limit") {
            let usageName = rule.usageTimerName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            rule.usageTimerName = usageName.isEmpty ? nil : usageName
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
  @State private var error: String?
  let rules: [ScreenTimeRule]
  let onSave: (ScreenTimeBlock) -> String?

  init(block: ScreenTimeBlock, rules: [ScreenTimeRule], onSave: @escaping (ScreenTimeBlock) -> String?) {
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
          Text("An earlier end time means the block ends the next day. Short blocks depend on Screen Time delivering a start warning on time.")
        }
        Section("Starts on") {
          ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { day in
            Toggle(Calendar.current.weekdaySymbols[day - 1], isOn: membership(day, in: $block.days))
          }
        }
        Section("Apps to shield") {
          RuleMembers(rules: rules, selected: $block.apps)
        }
        if let error { Text(error).font(.footnote).foregroundStyle(.secondary) }
      }
      .navigationTitle("Focus block")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save block") {
            error = onSave(block)
            if error == nil { dismiss() }
          }
          .disabled(block.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            block.apps.isEmpty || block.days.isEmpty || block.duration == 0)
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

@available(iOS 16.0, *)
struct ProtectedUsageView: View {
  @Environment(\.dismiss) private var dismiss
  @State private var days: Int
  let applications: Set<ApplicationToken>
  private let onDone: (() -> Void)?

  init(applications: Set<ApplicationToken>, initialDays: Int, onDone: (() -> Void)? = nil) {
    self.applications = applications
    self.onDone = onDone
    _days = State(initialValue: initialDays)
  }

  var body: some View {
    NavigationStack {
      VStack {
        Picker("Period", selection: $days) {
          Text("Today").tag(0)
          Text("7 days").tag(7)
          Text("28 days").tag(28)
          Text("Compare weeks").tag(14)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal)
        DeviceActivityReport(.init(days == 14 ? "focous.compare-weeks" : "focous.selected-apps"),
                             filter: protectedUsageFilter(applications: applications, days: days))
          .id(days)
      }
      .navigationTitle("Usage report")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") {
            if let onDone { onDone() } else { dismiss() }
          }
        }
      }
    }
  }
}

@available(iOS 16.0, *)
private func protectedUsageFilter(applications: Set<ApplicationToken>, days: Int) -> DeviceActivityFilter {
  let calendar = Calendar.current
  let today = calendar.startOfDay(for: Date())
  let start = calendar.date(byAdding: .day, value: -days, to: today) ?? today
  let end = days > 0 ? today : calendar.date(byAdding: .day, value: 1, to: today) ?? Date()
  return DeviceActivityFilter(
    segment: .daily(during: DateInterval(start: start, end: end)),
    devices: .init([.iPhone, .iPad]),
    applications: applications
  )
}

@available(iOS 16.0, *)
@MainActor
final class ProtectedUsageSummaryFactory: NSObject, @preconcurrency FlutterPlatformViewFactory {
  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
    let rules = AuthorizationCenter.shared.authorizationStatus == .approved
      ? (try? ScreenTimeStorage.read())?.rules ?? [] : []
    return ProtectedUsageSummaryPlatformView(frame: frame, applications: Set(rules.map(\.application)))
  }
}

@available(iOS 16.0, *)
@MainActor
private final class ProtectedUsageSummaryPlatformView: NSObject, @preconcurrency FlutterPlatformView {
  private let host: UIHostingController<ProtectedUsageSummary>

  init(frame: CGRect, applications: Set<ApplicationToken>) {
    host = UIHostingController(rootView: ProtectedUsageSummary(applications: applications))
    super.init()
    host.view.frame = frame
    host.view.backgroundColor = .clear
  }

  func view() -> UIView { host.view }
}

@available(iOS 16.0, *)
private struct ProtectedUsageSummary: View {
  let applications: Set<ApplicationToken>

  var body: some View {
    Group {
      if applications.isEmpty {
        Text("Choose apps in Screen Time to see their usage.")
          .font(.subheadline).foregroundStyle(.secondary)
      } else {
        DeviceActivityReport(.init("focous.week-progress"),
                             filter: protectedUsageFilter(applications: applications, days: 7))
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}
