import ManagedSettings
import ManagedSettingsUI
import UIKit

final class FocusShield: ShieldConfigurationDataSource {
  override func configuration(shielding application: Application) -> ShieldConfiguration {
    let now = Date()
    let plan = ScreenTimeStorage.plan()
    var state = try? ScreenTimeStorage.read()
    state?.advance(to: now)
    let rule = state?.rules.first { $0.application == application.token }
    guard let rule, let state, let reason = state.shield(for: rule, plan: plan, at: now) else {
      // iOS may ask for a shield while the settings are changing.
      return screen(title: "Refreshing protection", message: "Continue to apply the current rules.",
                    primary: "Continue", secondary: nil)
    }
    let next = state.nextStep(for: plan, at: now)
    if case .openingPause(let step) = reason {
      let prompt = step.started == true
        ? "Try 5 more minutes on \(step.title)." : "Your next step is \(step.title)."
      return screen(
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
    if bonus {
      message = "Today’s work is done. You earned one five-minute break."
    } else if pending, next != nil {
      message += "\n\nYour work is still unfinished. Take the next step."
    }
    if let prompt = rule.personalPrompt, !bonus { message += "\n\n" + prompt }
    if let next, !bonus { message = startInstructions(for: "\(message)\n\nNext: \(next.title)") }

    let start = next == nil ? "Close app" : next?.started == true ? "Try 5 more minutes" : "Start 5 minutes"
    return screen(title: title, message: message, primary: bonus ? "Use my 5 minutes" : start,
                  secondary: bonus || next != nil ? "Close app" : nil)
  }

  private func startInstructions(for message: String) -> String {
    if #available(iOS 26.5, *) { return message }
    return "\(message)\n\nOpen FOCOUS if notifications are off."
  }

  private func screen(title: String, message: String, primary: String, secondary: String?) -> ShieldConfiguration {
    let dark = UIColor(red: 0.06, green: 0.08, blue: 0.06, alpha: 1)
    let lime = UIColor(red: 0.83, green: 0.96, blue: 0.46, alpha: 1)
    return ShieldConfiguration(
      backgroundColor: dark,
      icon: UIImage(systemName: "lock.shield.fill")?.withTintColor(lime, renderingMode: .alwaysOriginal),
      title: .init(text: title, color: .white),
      subtitle: .init(text: message, color: .white),
      primaryButtonLabel: .init(text: primary, color: dark),
      primaryButtonBackgroundColor: lime,
      secondaryButtonLabel: secondary.map { .init(text: $0, color: .white) }
    )
  }
}
