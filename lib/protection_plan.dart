part of 'plan.dart';

class TaskLock {
  const TaskLock(this.stepId, {this.apps = const {}});

  final String stepId;
  final Set<String> apps;

  Map<String, Object> toJson() => {'stepId': stepId, 'apps': apps.toList()};

  factory TaskLock.fromJson(Map<String, dynamic> json) => TaskLock(
    json['stepId'] as String,
    apps: (json['apps'] as List? ?? []).whereType<String>().toSet(),
  );
}

String? websiteDomain(String text) {
  final input = text.trim().toLowerCase();
  final uri = Uri.tryParse(input.contains('://') ? input : 'https://$input');
  if (uri == null ||
      !['https', 'http'].contains(uri.scheme) ||
      uri.userInfo.isNotEmpty ||
      uri.host.length > 253) {
    return null;
  }
  final host = uri.host.endsWith('.')
      ? uri.host.substring(0, uri.host.length - 1)
      : uri.host;
  final labels = host.split('.');
  final label = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
  if (labels.length < 2 ||
      !labels.every(label.hasMatch) ||
      !RegExp(r'[a-z]').hasMatch(labels.last)) {
    return null;
  }
  return host;
}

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

class QuickFocus {
  const QuickFocus({required this.until, required this.apps});

  final int until;
  final Set<String> apps;

  bool isActive(DateTime now) =>
      apps.isNotEmpty && now.millisecondsSinceEpoch < until;

  Map<String, Object> toJson() => {'until': until, 'apps': apps.toList()};

  factory QuickFocus.fromJson(Map<String, dynamic> json) => QuickFocus(
    until: json['until'] as int,
    apps: (json['apps'] as List).whereType<String>().toSet(),
  );
}
