import DeviceActivity
import FamilyControls
import ManagedSettings
import SwiftUI

@main
struct FocusUsageReport: DeviceActivityReportExtension {
  var body: some DeviceActivityReportScene {
    SelectedAppsScene(context: .init("focous.selected-apps"), compareWeeks: false) {
      UsageReportView(report: $0)
    }
    SelectedAppsScene(context: .init("focous.compare-weeks"), compareWeeks: true) {
      UsageReportView(report: $0)
    }
    SelectedAppsScene(context: .init("focous.week-progress"), compareWeeks: false) {
      WeekProgressUsageView(report: $0)
    }
  }
}

private struct AppUsage: Identifiable {
  let id: ApplicationToken
  let seconds: TimeInterval
}

private struct UsageReportData {
  let rows: [AppUsage]
  let days: Int
  var weeks: [WeekUsage] = []

  var total: TimeInterval { rows.reduce(0) { $0 + $1.seconds } }
}

private struct WeekUsage: Identifiable {
  let id: String
  let seconds: TimeInterval
  let days: Int

  var average: TimeInterval { days > 0 ? seconds / Double(days) : 0 }
}

private struct SelectedAppsScene<Content: View>: DeviceActivityReportScene {
  let context: DeviceActivityReport.Context
  let compareWeeks: Bool
  let content: (UsageReportData) -> Content

  func makeConfiguration(representing data: DeviceActivityResults<DeviceActivityData>) async -> UsageReportData {
    var usage: [ApplicationToken: TimeInterval] = [:]
    var days: [Date: TimeInterval] = [:]
    let calendar = Calendar.current
    for await device in data {
      for await period in device.activitySegments {
        let day = calendar.startOfDay(for: period.dateInterval.start)
        var seconds: TimeInterval = 0
        for await category in period.categories {
          for await activity in category.applications {
            guard let token = activity.application.token else { continue }
            usage[token, default: 0] += activity.totalActivityDuration
            seconds += activity.totalActivityDuration
          }
        }
        days[day, default: 0] += seconds
      }
    }
    let rows = usage.map { AppUsage(id: $0.key, seconds: $0.value) }.sorted { $0.seconds > $1.seconds }
    var report = UsageReportData(rows: rows, days: days.count)
    if compareWeeks {
      let today = calendar.startOfDay(for: Date())
      if let boundary = calendar.date(byAdding: .day, value: -7, to: today),
         let first = calendar.date(byAdding: .day, value: -14, to: today) {
        let recent = days.filter { $0.key >= boundary && $0.key < today }
        let earlier = days.filter { $0.key >= first && $0.key < boundary }
        report.weeks = [
          WeekUsage(id: "Last 7 complete days", seconds: recent.values.reduce(0, +), days: recent.count),
          WeekUsage(id: "Previous 7 days", seconds: earlier.values.reduce(0, +), days: earlier.count),
        ]
      }
    }
    return report
  }
}

private struct UsageReportView: View {
  let report: UsageReportData

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        Text("Protected app usage").font(.headline)
        if report.weeks.isEmpty {
          Text(usageDuration(report.total))
            .font(.system(.largeTitle, design: .rounded).bold())
          if report.days > 1 {
            Text("\(usageDuration(report.total / Double(report.days))) per recorded day")
              .foregroundStyle(.secondary)
          }
        } else {
          let longest = max(1, report.weeks.map(\.average).max() ?? 0)
          ForEach(report.weeks) { week in
            VStack(alignment: .leading, spacing: 5) {
              Text(week.id)
              if week.days > 0 {
                ProgressView(value: week.average, total: longest)
                Text("\(usageDuration(week.average)) per day · \(week.days) recorded")
                  .font(.caption).foregroundStyle(.secondary)
              } else {
                Text("No data recorded").font(.caption).foregroundStyle(.secondary)
              }
            }
          }
          if !report.rows.isEmpty { Text("Total across both weeks").font(.subheadline.bold()) }
        }
        if report.rows.isEmpty {
          Text("Screen Time has no activity to show for these apps in this period.")
            .foregroundStyle(.secondary)
        }
        ForEach(report.rows) { row in
          HStack {
            Label(row.id).lineLimit(1)
            Spacer()
            Text(usageDuration(row.seconds)).monospacedDigit()
          }
        }
      }
      .padding()
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

private struct WeekProgressUsageView: View {
  let report: UsageReportData

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      if report.days > 0, !report.rows.isEmpty {
        Text("\(usageDuration(report.total / Double(report.days))) per day")
          .foregroundStyle(.primary)
        Text("\(report.days) of the last 7 days recorded")
      } else {
        Text("No usage recorded for these apps in the last 7 complete days.")
      }
    }
    .font(.subheadline)
    .foregroundStyle(.secondary)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .accessibilityElement(children: .combine)
  }
}

private func usageDuration(_ seconds: TimeInterval) -> String {
  let minutes = Int(seconds) / 60
  if seconds > 0 && minutes == 0 { return "Under 1 min" }
  return minutes >= 60 ? "\(minutes / 60) hr \(minutes % 60) min" : "\(minutes) min"
}
