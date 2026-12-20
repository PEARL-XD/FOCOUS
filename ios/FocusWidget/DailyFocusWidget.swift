import SwiftUI
import WidgetKit
import ActivityKit

private struct DailyFocusEntry: TimelineEntry {
  let date: Date
  let step: String
  let quote: String
  let progress: String
  var theme: String? = nil
  var stepID: String? = nil
  var completionNeedsApp: Bool = false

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
private struct WidgetTaskLock: Decodable {
  let enabled: Bool
  let pauseAt: Date?
  let taskLockApps: Set<UUID>?

  static func read() -> WidgetTaskLock? {
    guard let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: RecoveryPlan.group),
          let data = try? Data(contentsOf: folder.appendingPathComponent("screen-time.json")) else { return nil }
    return try? JSONDecoder().decode(Self.self, from: data)
  }

  func active(at date: Date) -> Bool {
    enabled && taskLockApps?.isEmpty == false && (pauseAt.map { $0 > date } ?? true)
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
    let lock = WidgetTaskLock.read()
    let deadlines = [lock?.pauseAt].compactMap { $0 }
    let dates = Set(quoteChanges + stepTimes + deadlines).filter { $0 > now && $0 < tomorrow }.sorted()
    completion(Timeline(entries: ([now] + dates + [tomorrow]).map { entry(at: $0, plan: plan, lock: lock) },
                        policy: .atEnd))
  }

  private func readPlan() -> RecoveryPlan? {
    WidgetPlanStore.snapshot()
  }

  private func entry(at date: Date, plan: RecoveryPlan?, lock: WidgetTaskLock? = WidgetTaskLock.read()) -> DailyFocusEntry {
    let summary = plan?.todaySummary(at: date) ?? (complete: 0, pending: 0)
    let locked = lock?.active(at: date) == true ? plan?.lockedStep : nil
    let next = locked ?? plan?.next(at: date) ?? plan?.upcomingToday(at: date)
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
                           stepID: next?.id, completionNeedsApp: next.flatMap { step in
                             plan.map { WidgetPlanStore.completionNeedsApp(step, in: $0, at: date) }
                           } ?? false)
  }
}

private struct DailyFocusView: View {
  @Environment(\.widgetFamily) private var family
  let entry: DailyFocusEntry

  var body: some View {
    if family == .accessoryRectangular {
      VStack(alignment: .leading, spacing: 1) {
        Text(entry.step).font(.headline).lineLimit(1).privacySensitive()
        HStack(spacing: 4) {
          Text(entry.progress).font(.caption2)
          if #available(iOS 17, *), let id = entry.stepID {
            Spacer(minLength: 0)
            widgetActions(id, compact: true)
          }
        }
        Text(entry.quote).font(.caption2).lineLimit(1)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    } else {
      VStack(alignment: .leading, spacing: 6) {
        Text("FOCOUS").font(.caption2.bold()).foregroundStyle(entry.colors.accent)
        Text(entry.step).font(.headline).lineLimit(2).privacySensitive()
        Text(entry.progress).font(.caption).monospacedDigit()
        Text(entry.quote).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        if #available(iOS 17, *), let id = entry.stepID {
          widgetActions(id, compact: false)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
  }

  @available(iOS 17, *)
  private func widgetActions(_ id: String, compact: Bool) -> some View {
    HStack(spacing: compact ? 4 : 8) {
      Button(intent: ActOnFocusWidgetStep(stepID: id)) {
        widgetLabel("Start 5 min", image: "play.fill", compact: compact)
      }
      if entry.completionNeedsApp {
        Button(intent: ActOnFocusWidgetStep(stepID: id, complete: true)) {
          widgetLabel("Mark done", image: "checkmark", compact: compact)
        }
      } else {
        Button(intent: CompleteFocusWidgetStep(stepID: id)) {
          widgetLabel("Mark done", image: "checkmark", compact: compact)
        }
      }
    }
    .font(.caption2.bold())
    .buttonStyle(.borderless)
    .tint(compact ? .primary : entry.colors.accent)
  }

  @ViewBuilder
  private func widgetLabel(_ title: LocalizedStringKey, image: String, compact: Bool) -> some View {
    if compact {
      Label(title, systemImage: image).labelStyle(.iconOnly)
    } else {
      Label(title, systemImage: image).labelStyle(.titleOnly).lineLimit(1).minimumScaleFactor(0.85)
    }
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
    .description("See the next step, today’s progress, and a quote.")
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
