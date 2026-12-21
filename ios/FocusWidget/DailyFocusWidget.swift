import SwiftUI
import WidgetKit
import ActivityKit

private enum DailyFocusPanel: Int { case step, actions, quote }

private struct DailyFocusEntry: TimelineEntry {
  let date: Date
  let step: String
  let quote: String
  let progress: String
  var theme: String? = nil
  var stepID: String? = nil
  var completionNeedsApp: Bool = false
  var panel: DailyFocusPanel = .step
  var scheduledAt: Date? = nil
  var canStartBlock = false
  var focusBlockID: UUID? = nil
  var focusEndsAt: Date? = nil
  var endNeedsDelay = false

  var colors: (background: Color, accent: Color) {
    switch theme {
    case "ember": return (Color(red: 0.16, green: 0.09, blue: 0.08), Color(red: 1, green: 0.64, blue: 0.43))
    case "ice": return (Color(red: 0.09, green: 0.12, blue: 0.17), Color(red: 0.68, green: 0.84, blue: 1))
    case "violet": return (Color(red: 0.14, green: 0.11, blue: 0.2), Color(red: 0.87, green: 0.77, blue: 1))
    case "slate": return (Color(red: 0.10, green: 0.12, blue: 0.13), Color(red: 0.71, green: 0.90, blue: 0.84))
    default: return (Color(red: 0.06, green: 0.08, blue: 0.06), Color(red: 0.83, green: 0.96, blue: 0.46))
    }
  }
}

// Read only enough of the atomic Screen Time snapshot to mirror the shield.
// The widget never needs the protected application tokens.
private struct WidgetProtection: Decodable {
  struct Rule: Decodable { let id: UUID }
  struct QuickFocus: Decodable { let id: UUID; let until: Date }
  struct Options: Decodable { let pauseDelay: Int? }

  let enabled: Bool
  let pauseAt: Date?
  let taskLockApps: Set<UUID>?
  let rules: [Rule]
  let quickFocus: QuickFocus?
  let options: Options?

  static func read() -> WidgetProtection? {
    guard let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: RecoveryPlan.group),
          let data = try? Data(contentsOf: folder.appendingPathComponent("screen-time.json")) else { return nil }
    return try? JSONDecoder().decode(Self.self, from: data)
  }

  func running(at date: Date) -> Bool {
    enabled && (pauseAt.map { $0 > date } ?? true)
  }
}

private struct DailyFocusProvider: TimelineProvider {
  func placeholder(in context: Context) -> DailyFocusEntry {
    DailyFocusEntry(date: Date(), step: "Take the next step",
                    quote: "Keep the promise you made.", progress: "1 done · 2 left")
  }

  func getSnapshot(in context: Context, completion: @escaping (DailyFocusEntry) -> Void) {
    completion(context.isPreview ? placeholder(in: context) : entry(at: Date(), plan: readPlan()))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<DailyFocusEntry>) -> Void) {
    let now = Date()
    let calendar = Calendar.current
    let today = calendar.startOfDay(for: now)
    let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? now.addingTimeInterval(86400)
    let plan = readPlan()
    let quoteChanges = (plan?.quoteMinutes ?? [480, 1200]).compactMap {
      calendar.date(bySettingHour: $0 / 60, minute: $0 % 60, second: 0, of: today)
    }
    let activeSteps = (plan?.steps ?? []) + (plan?.otherGoalSteps ?? [])
    let stepTimes = activeSteps.compactMap { step -> Date? in
      guard step.day == RecoveryPlan.dayKey(now), step.done != true,
            let minute = step.startMinute else { return nil }
      return calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: today)
    }
    let protection = WidgetProtection.read()
    let deadlines = [protection?.pauseAt, protection?.quickFocus?.until].compactMap { $0 }
    let rotation: [Date]
    if context.family == .systemSmall || context.family == .systemMedium {
      rotation = stride(from: today.timeIntervalSinceReferenceDate,
                        to: tomorrow.timeIntervalSinceReferenceDate, by: 1800)
        .map { Date(timeIntervalSinceReferenceDate: $0) }
    } else {
      rotation = []
    }
    let dates = Set(quoteChanges + stepTimes + deadlines + rotation)
      .filter { $0 > now && $0 < tomorrow }.sorted()
    let entries = ([now] + dates + [tomorrow]).map { entry(at: $0, plan: plan, protection: protection) }
    completion(Timeline(entries: entries, policy: .atEnd))
  }

  private func readPlan() -> RecoveryPlan? {
    WidgetPlanStore.snapshot()
  }

  private func entry(at date: Date, plan: RecoveryPlan?,
                     protection: WidgetProtection? = WidgetProtection.read()) -> DailyFocusEntry {
    let summary = plan?.todaySummary(at: date) ?? (complete: 0, pending: 0)
    let locked = protection?.running(at: date) == true && protection?.taskLockApps?.isEmpty == false
      ? plan?.lockedStep : nil
    let actionable = locked?.isDue(at: date) == true ? locked : plan?.openingStep(at: date)
    let next = actionable ?? plan?.upcomingToday(at: date)
    let calendar = Calendar.current
    let scheduledAt = actionable == nil ? next?.startMinute.flatMap { minute in
      calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: date)
    } : nil
    let block = protection?.running(at: date) == true ? protection?.quickFocus : nil
    let activeBlock = block.flatMap { $0.until > date ? $0 : nil }
    let slot = (calendar.component(.hour, from: date) * 2 + calendar.component(.minute, from: date) / 30) % 3
    let quotes = [
      "Scroll less. Finish what you started.",
      "You made the plan. Do the next step.",
      "Five honest minutes beat another delay.",
      "Keep the promise you made today.",
    ]
    let done = summary.complete > 0 && summary.pending == 0
    return DailyFocusEntry(date: date, step: next?.title ?? (done ? "Today’s work is done" : "Plan your next step"),
                           quote: done ? "You followed through." : (plan ?? RecoveryPlan()).wallpaperQuote(at: date, fallback: quotes),
                           progress: "\(summary.complete) done · \(summary.pending) left", theme: plan?.wallpaperTheme,
                           stepID: actionable?.id, completionNeedsApp: actionable.flatMap { step in
                             plan.map { WidgetPlanStore.completionNeedsApp(step, in: $0, at: date) }
                           } ?? false,
                           panel: DailyFocusPanel(rawValue: slot) ?? .step, scheduledAt: scheduledAt,
                           canStartBlock: protection?.rules.isEmpty == false,
                           focusBlockID: activeBlock?.id, focusEndsAt: activeBlock?.until,
                           endNeedsDelay: (protection?.options?.pauseDelay ?? 0) > 0)
  }
}

private struct DailyFocusView: View {
  @Environment(\.widgetFamily) private var family
  let entry: DailyFocusEntry

  var body: some View {
    if family == .accessoryRectangular {
      VStack(alignment: .leading, spacing: 3) {
        Text(entry.step).font(.headline).lineLimit(1).minimumScaleFactor(0.9).privacySensitive()
        HStack(spacing: 5) {
          Image(systemName: entry.scheduledAt == nil ? "checkmark.circle" : "clock")
            .accessibilityHidden(true)
          progressOrTime.font(.subheadline).lineLimit(1)
        }
        .widgetAccentable()
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    } else {
      VStack(alignment: .leading, spacing: 5) {
        if entry.panel == .quote {
          Text(entry.quote).font(.headline).lineLimit(3).minimumScaleFactor(0.85)
          Text(entry.progress).font(.caption).foregroundStyle(.secondary)
        } else {
          Text(entry.step).font(.headline).lineLimit(2).privacySensitive()
          if entry.panel == .actions, #available(iOS 17, *), let id = entry.stepID {
            widgetActions(id)
          } else {
            progressOrTime.font(.caption).foregroundStyle(.secondary)
          }
        }
        Spacer(minLength: 2)
        if #available(iOS 17, *), entry.canStartBlock { focusButton }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }

  @ViewBuilder
  private var progressOrTime: some View {
    if let scheduledAt = entry.scheduledAt {
      Text(scheduledAt, style: .time).accessibilityLabel(Text("Scheduled for \(scheduledAt, style: .time)"))
    } else {
      Text(entry.progress).monospacedDigit()
    }
  }

  @available(iOS 17, *)
  private var focusButton: some View {
    let label = entry.focusBlockID == nil ? "Focus 25 min" : entry.endNeedsDelay ? "Manage focus" : "End focus"
    return Button(intent: ChangeWidgetFocusBlock(blockID: entry.focusBlockID?.uuidString ?? "")) {
      HStack(spacing: 4) {
        Image(systemName: entry.focusBlockID == nil ? "shield" : "shield.fill")
        Text(label).lineLimit(1)
        if family == .systemMedium, let until = entry.focusEndsAt {
          Text(until, style: .time).monospacedDigit()
        }
      }
    }
    .buttonStyle(.borderless)
    .font(.caption.bold())
    .tint(entry.colors.accent)
  }

  @available(iOS 17, *)
  private func widgetActions(_ id: String) -> some View {
    HStack(spacing: 6) {
      Button(intent: ActOnFocusWidgetStep(stepID: id)) {
        Text("Start 5 min")
      }
      if entry.completionNeedsApp {
        Button(intent: ActOnFocusWidgetStep(stepID: id, complete: true)) {
          Text("Mark done")
        }
      } else {
        Button(intent: CompleteFocusWidgetStep(stepID: id)) {
          Text("Mark done")
        }
      }
    }
    .font(.caption2.bold())
    .lineLimit(1)
    .minimumScaleFactor(0.8)
    .buttonStyle(.borderless)
    .tint(entry.colors.accent)
  }
}

@main
struct FocusWidgets: WidgetBundle {
  @WidgetBundleBuilder
  var body: some Widget {
    DailyFocusWidget()
    if #available(iOS 16.2, *) { ProtectedUsageLiveWidget() }
  }
}

struct DailyFocusWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: RecoveryPlan.widgetKind, provider: DailyFocusProvider()) { entry in
      if #available(iOS 17, *) {
        DailyFocusView(entry: entry).preferredColorScheme(.dark)
          .containerBackground(entry.colors.background, for: .widget)
      } else {
        DailyFocusView(entry: entry).preferredColorScheme(.dark).padding().background(entry.colors.background)
      }
    }
    .configurationDisplayName("Daily Focus")
    .description("See your next step and today’s progress. On the Home Screen, start a focus block or act on a step.")
    .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
  }
}

@available(iOS 16.2, *)
private struct ProtectedUsageLiveWidget: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: ProtectedUsageActivity.self) { context in
      VStack(alignment: .leading, spacing: 6) {
        Text(context.attributes.name).font(.headline).privacySensitive()
        Text(context.state.summary).font(.subheadline).privacySensitive()
        if context.isStale {
          Text("Visit timer ended").font(.caption).foregroundStyle(.secondary)
        } else {
          HStack {
            Text("Elapsed")
            Text(timerInterval: context.attributes.startedAt...context.attributes.expiresAt, countsDown: false)
              .monospacedDigit()
            if let minutes = context.state.trackedMinutes, minutes > 0 {
              Text("\(minutes)+ min in app").privacySensitive()
            }
          }
          .font(.caption).foregroundStyle(.secondary)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding()
      .activityBackgroundTint(Color(red: 0.06, green: 0.08, blue: 0.06))
      .activitySystemActionForegroundColor(.white)
      .foregroundStyle(.white)
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) { Image(systemName: "timer") }
        DynamicIslandExpandedRegion(.center) { Text(context.attributes.name).privacySensitive() }
        DynamicIslandExpandedRegion(.bottom) { Text(context.state.summary).font(.caption).privacySensitive() }
      } compactLeading: {
        Image(systemName: "timer")
      } compactTrailing: {
        Text("≤\(context.state.maximumLeft)m").font(.caption2).monospacedDigit()
          .accessibilityLabel("Up to \(context.state.maximumLeft) minutes left").privacySensitive()
      } minimal: {
        Image(systemName: "timer")
      }
    }
  }
}
