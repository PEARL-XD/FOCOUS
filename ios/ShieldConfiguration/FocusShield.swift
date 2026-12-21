import ManagedSettings
import ManagedSettingsUI
import UIKit

final class FocusShield: ShieldConfigurationDataSource {
  private struct Content: Equatable {
    let title: String
    let message: String
    let primary: String
    var secondary: String? = nil
  }

  override func configuration(shielding application: Application) -> ShieldConfiguration {
    let now = Date()
    let plan = ScreenTimeStorage.plan()
    let fallback = Content(title: "App protected",
                           message: "Open FOCOUS to check this app’s limit and protection settings.",
                           primary: "Check protection")
    guard var state = try? ScreenTimeStorage.readForShield() else { return screen(fallback) }
    state.advance(to: now)
    let exact = application.token.flatMap { token in state.rules.first { $0.application == token } }
    let matchingRule = exact ?? application.bundleIdentifier.flatMap { bundle in
      state.rules.first { Application(token: $0.application).bundleIdentifier == bundle }
    }
    if let rule = matchingRule {
      let reason = state.shield(for: rule, plan: plan, at: now)
      return screen(reason.map { content(for: $0, rule: rule, state: state, plan: plan, at: now) } ?? fallback)
    }
    // The configuration extension can receive a missing or different token.
    // Use the shared presentation only if all currently blocked apps agree.
    let candidates = state.rules.compactMap { rule in
      state.shield(for: rule, plan: plan, at: now).map {
        content(for: $0, rule: rule, state: state, plan: plan, at: now)
      }
    }
    guard let first = candidates.first, candidates.allSatisfy({ $0 == first }) else { return screen(fallback) }
    return screen(first)
  }

  private func content(for reason: ScreenTimeShield, rule: ScreenTimeRule,
                       state: ScreenTimeState, plan: RecoveryPlan?, at now: Date) -> Content {
    if case .openingPause(let step) = reason {
      let prompt = step.started == true
        ? "Try 5 more minutes on \(step.title)." : "Your next step is \(step.title)."
      return Content(
        title: "Pause before opening",
        message: startInstructions(for: prompt),
        primary: "Start my next step",
        secondary: "Use the app for 2 minutes"
      )
    }
    let bonus = state.canRedeem(for: rule.id, plan: plan, at: now)
    let pending = (plan?.todaySummary(at: now).pending ?? 0) > 0
    let title: String
    var message: String
    switch reason {
    case .task:
      title = "Finish the task first"
      message = "Mark the selected step done to lift this lock."
    case .focusBlock:
      title = reason.status
      message = "This app is blocked until the focus block ends."
    case .dailyLimit:
      title = "Time’s up."
      message = "You reached this app’s daily Screen Time limit."
    case .sharedBudget(let name):
      title = "Shared limit reached"
      message = "The apps in \(name) used their shared time for today."
    case .openingPause:
      title = reason.status
      message = "Your daily limit still applies."
    }
    let next = reason.recoveryStep(in: plan, at: now)
    if bonus {
      message += "\n\nYou can use one five-minute extension today."
    } else if pending, next != nil {
      message += "\n\nYour work is still unfinished. Take the next step."
    }
    if let prompt = rule.personalPrompt, !bonus { message += "\n\n" + prompt }
    if let next, !bonus { message = startInstructions(for: "\(message)\n\nNext: \(next.title)") }

    let start = next == nil ? "Open FOCOUS" : next?.started == true ? "Try 5 more minutes" : "Start 5 minutes"
    return Content(title: title, message: message, primary: start,
                   secondary: bonus ? "Use 5 extra minutes" : nil)
  }

  private func startInstructions(for message: String) -> String {
    if #available(iOS 26.5, *) { return message }
    return "\(message)\n\nOpen FOCOUS if notifications are off."
  }

  private func screen(_ content: Content) -> ShieldConfiguration {
    let dark = UIColor(red: 0.06, green: 0.08, blue: 0.06, alpha: 1)
    let lime = UIColor(red: 0.83, green: 0.96, blue: 0.46, alpha: 1)
    return ShieldConfiguration(
      backgroundColor: dark,
      icon: UIImage(systemName: "lock.shield.fill")?.withTintColor(lime, renderingMode: .alwaysOriginal),
      title: .init(text: content.title, color: .white),
      subtitle: .init(text: content.message, color: .white),
      primaryButtonLabel: .init(text: content.primary, color: dark),
      primaryButtonBackgroundColor: lime,
      secondaryButtonLabel: content.secondary.map { .init(text: $0, color: .white) }
    )
  }
}
