part of 'plan.dart';

FocusMode? _appMode(Object? value) =>
    FocusMode.values.where((mode) => mode.name == value).firstOrNull;

int _budgetMinutes(Object? value) => (value is int ? value : 30).clamp(1, 720);

bool _isWeekend(DateTime date) => date.weekday >= DateTime.saturday;

class SharedBudget {
  const SharedBudget({
    required this.id,
    required this.name,
    required this.minutes,
    this.weekendMinutes,
    required this.apps,
  });

  final String id, name;
  final int minutes;
  final int? weekendMinutes;
  final Set<String> apps;

  int minutesOn(DateTime date) =>
      _isWeekend(date) ? weekendMinutes ?? minutes : minutes;

  SharedBudget withApps(Set<String> selected) => SharedBudget(
    id: id,
    name: name,
    minutes: minutes,
    weekendMinutes: weekendMinutes,
    apps: selected,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'minutes': minutes,
    'weekendMinutes': weekendMinutes,
    'apps': apps.toList(),
  };

  factory SharedBudget.fromJson(Map<String, dynamic> json) => SharedBudget(
    id: json['id'] as String,
    name: json['name'] as String,
    minutes: _budgetMinutes(json['minutes']),
    weekendMinutes: json['weekendMinutes'] == null
        ? null
        : _budgetMinutes(json['weekendMinutes']),
    apps: (json['apps'] as List).whereType<String>().toSet(),
  );
}

class FocusBlock {
  const FocusBlock({
    required this.id,
    required this.name,
    required this.days,
    required this.startMinute,
    required this.endMinute,
    required this.apps,
  });

  final String id, name;
  final Set<int> days;
  final int startMinute, endMinute;
  final Set<String> apps;

  bool isActive(DateTime date) {
    final minute = date.hour * 60 + date.minute;
    if (startMinute == endMinute) return false;
    if (startMinute < endMinute) {
      return days.contains(date.weekday) &&
          minute >= startMinute &&
          minute < endMinute;
    }
    final previousDay = (date.weekday + 5) % 7 + 1;
    return (days.contains(date.weekday) && minute >= startMinute) ||
        (days.contains(previousDay) && minute < endMinute);
  }

  FocusBlock withApps(Set<String> selected) => FocusBlock(
    id: id,
    name: name,
    days: days,
    startMinute: startMinute,
    endMinute: endMinute,
    apps: selected,
  );

  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'days': days.toList(),
    'startMinute': startMinute,
    'endMinute': endMinute,
    'apps': apps.toList(),
  };

  factory FocusBlock.fromJson(Map<String, dynamic> json) => FocusBlock(
    id: json['id'] as String,
    name: json['name'] as String,
    days: (json['days'] as List)
        .whereType<int>()
        .where((day) => day >= 1 && day <= 7)
        .toSet(),
    startMinute: (json['startMinute'] as int).clamp(0, 1439),
    endMinute: (json['endMinute'] as int).clamp(0, 1439),
    apps: (json['apps'] as List).whereType<String>().toSet(),
  );
}
