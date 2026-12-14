import UserNotifications

enum ReminderTone: String {
  case reminder = "focous-reminder.wav"
  case urgent = "focous-urgent.wav"

  var notificationSound: UNNotificationSound {
    UNNotificationSound(named: UNNotificationSoundName(rawValue: rawValue))
  }
}
