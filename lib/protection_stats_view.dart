part of 'views.dart';

class ProtectionStatsSheet extends StatelessWidget {
  const ProtectionStatsSheet({
    super.key,
    required this.history,
    required this.android,
    required this.showUsage,
  });

  final Future<List<ProtectionDay>> history;
  final bool android, showUsage;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .8,
      ),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        children: [
          const PageHeading('Protection stats'),
          FutureBuilder<List<ProtectionDay>>(
            future: history,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Text('Could not load protection stats.');
              }
              final days = snapshot.data;
              if (days == null) {
                return const Center(child: CircularProgressIndicator());
              }
              if (days.isEmpty) {
                return const Surface(
                  child: Text(
                    'Stats appear once FOCOUS records protection activity.',
                  ),
                );
              }
              return _summary(days, DateTime.now());
            },
          ),
          if (showUsage)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: OutlinedButton.icon(
                onPressed: () => Navigator.pop(context, true),
                icon: const Icon(Icons.bar_chart),
                label: const Text('Compare Screen Time weeks'),
              ),
            ),
        ],
      ),
    ),
  );

  Widget _summary(List<ProtectionDay> days, DateTime now) {
    final today = dayKey(now);
    final first = dayKey(calendarDay(now, -6));
    final recent = days.where(
      (day) => day.day.compareTo(first) >= 0 && day.day.compareTo(today) <= 0,
    );
    final observed = recent.where(
      (day) => day.budgetObserved && day.day != today,
    );
    final under = observed.where((day) => !day.hitBudget).length;
    final blocked = recent.fold(0, (total, day) => total + day.blocks);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Surface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                android
                    ? '$blocked app ${blocked == 1 ? 'visit' : 'visits'} blocked'
                    : '$blocked locked-screen ${blocked == 1 ? 'action' : 'actions'}',
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const Text(
                'Last 7 days, including today',
                style: TextStyle(color: muted),
              ),
              if (observed.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  '$under of ${observed.length} recorded ${observed.length == 1 ? 'day' : 'days'} below every budget',
                ),
                const Text(
                  'A day counts when protection recorded activity. Today is still in progress.',
                  style: TextStyle(color: muted),
                ),
              ],
            ],
          ),
        ),
        if (android) ...[const SizedBox(height: 14), _compareWeeks(days, now)],
      ],
    );
  }

  Widget _compareWeeks(List<ProtectionDay> all, DateTime now) {
    final today = dayKey(now);
    final boundary = dayKey(calendarDay(now, -7));
    final first = dayKey(calendarDay(now, -14));
    final current = all
        .where(
          (day) =>
              day.usageSeconds != null &&
              day.day.compareTo(boundary) >= 0 &&
              day.day.compareTo(today) < 0,
        )
        .toList();
    final prior = all
        .where(
          (day) =>
              day.usageSeconds != null &&
              day.day.compareTo(first) >= 0 &&
              day.day.compareTo(boundary) < 0,
        )
        .toList();
    int average(List<ProtectionDay> days) => days.isEmpty
        ? 0
        : days.fold(0, (total, day) => total + day.usageSeconds!) ~/
              days.length;
    final max = math.max(1, math.max(average(current), average(prior)));
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Protected app use',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          _week('Last 7 complete days', current.length, average(current), max),
          const SizedBox(height: 12),
          _week('Previous 7 days', prior.length, average(prior), max),
        ],
      ),
    );
  }

  Widget _week(String title, int days, int seconds, int max) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title),
      const SizedBox(height: 4),
      if (days > 0) ...[
        LinearProgressIndicator(value: seconds / max),
        const SizedBox(height: 4),
        Text(
          '${_duration(seconds)} per day · $days recorded',
          style: const TextStyle(color: muted),
        ),
      ] else
        const Text('No data recorded', style: TextStyle(color: muted)),
    ],
  );

  String _duration(int seconds) {
    if (seconds > 0 && seconds < 60) return 'Under 1 min';
    final minutes = seconds ~/ 60;
    return minutes < 60
        ? '$minutes min'
        : '${minutes ~/ 60} hr ${minutes % 60} min';
  }
}
