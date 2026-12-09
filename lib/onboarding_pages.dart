part of 'onboarding.dart';

class _Signal {
  const _Signal(this.icon, this.label, this.recap, this.guidance);

  final IconData icon;
  final String label, recap, guidance;
}

const reasonOptions = [
  _Signal(
    Icons.hourglass_empty,
    'My screen time crowds out things I care about.',
    'You want some of your time back.',
    'Start with the one app that takes more time than you meant to give it.',
  ),
  _Signal(
    Icons.flag_outlined,
    'I keep letting a good plan fade after the first few days.',
    'You want a plan you can come back to.',
    'Give yourself one step small enough to restart even on a busy day.',
  ),
  _Signal(
    Icons.center_focus_strong,
    'My attention keeps jumping while I’m trying to work.',
    'You want more uninterrupted time.',
    'Pick one distraction to limit and one task to give five quiet minutes.',
  ),
  _Signal(
    Icons.trending_up,
    'I want to feel like I’m making progress again.',
    'You want to see something moving forward.',
    'Choose a step you can finish today and let that be the first thing you track.',
  ),
];

const habitOptions = [
  _Signal(
    Icons.swipe_up,
    'A quick scroll turns into a much longer break.',
    'Quick breaks are stretching out.',
    'Put a daily limit on the app you tend to reach for. Pair the limit with a next step you can start right away.',
  ),
  _Signal(
    Icons.play_arrow,
    'I plan the work, then put off the first move.',
    'The first move is getting delayed.',
    'Make the first action something you can do in five minutes, like opening your notes and writing one line.',
  ),
  _Signal(
    Icons.nights_stay_outlined,
    'My day ends before I get to the thing I meant to do.',
    'Your priorities keep sliding to the end of the day.',
    'Give one priority a place on Today and make a little room for it before the day fills up.',
  ),
  _Signal(
    Icons.event_repeat,
    'After missing a day, I wait for a fresh start.',
    'One missed day makes it harder to return.',
    'Use the weekly check-in to move or shrink a step when plans change. You can pick it up again any day.',
  ),
];

class _Direction {
  const _Direction(this.icon, this.label, this.goal, this.step);

  final IconData icon;
  final String label, goal, step;
}

const directions = [
  _Direction(
    Icons.school_outlined,
    'Study and learn',
    'Build a regular study routine',
    'Review one topic and write one question',
  ),
  _Direction(
    Icons.work_outline,
    'Work and build something',
    'Make progress on my project',
    'Write down the next concrete change I can make',
  ),
  _Direction(
    Icons.fitness_center,
    'Move and get stronger',
    'Make time to exercise this week',
    'Pick a workout and get my gym gear ready',
  ),
  _Direction(
    Icons.spa_outlined,
    'Make space to unwind',
    'Create a calmer evening routine',
    'Put my phone away and take a five-minute break',
  ),
  _Direction(Icons.edit_outlined, 'Something else', '', ''),
];

class _OptionTile extends StatelessWidget {
  const _OptionTile({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.detail,
    this.multiple = false,
  });

  final IconData icon;
  final String label;
  final String? detail;
  final bool selected, multiple;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 9),
    child: Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? activePanel : panel,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(15),
          side: BorderSide(color: selected ? activeBorder : line),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 13,
            vertical: 4,
          ),
          leading: Icon(icon, size: 21, color: selected ? lime : muted),
          title: Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          subtitle: detail == null ? null : Text(detail!),
          trailing: Icon(
            selected
                ? Icons.check_circle
                : (multiple
                      ? Icons.check_box_outline_blank
                      : Icons.circle_outlined),
            size: 20,
            color: selected ? lime : muted,
          ),
          onTap: onTap,
        ),
      ),
    ),
  );
}

class _AccessCard extends StatelessWidget {
  const _AccessCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.granted,
    required this.onOpen,
  });

  final IconData icon;
  final String title, description;
  final bool granted;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 9),
    child: Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 21, color: lime),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              if (granted)
                const Icon(
                  Icons.check_circle,
                  size: 20,
                  color: lime,
                  semanticLabel: 'Enabled',
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(description, style: const TextStyle(color: muted, height: 1.4)),
          if (!granted)
            TextButton(
              onPressed: onOpen,
              child: Text('Enable ${title.toLowerCase()}'),
            ),
        ],
      ),
    ),
  );
}

class _UsageSummary extends StatelessWidget {
  const _UsageSummary({required this.usage, required this.apps});

  final RecentUsage usage;
  final List<Limit> apps;

  String _duration(int seconds) {
    if (seconds > 0 && seconds < 60) return '<1 min';
    final minutes = seconds ~/ 60;
    return minutes >= 60
        ? '${minutes ~/ 60} hr ${minutes % 60} min'
        : '$minutes min';
  }

  @override
  Widget build(BuildContext context) {
    final note = usage.days == 1
        ? 'Based on 1 recorded day. Today is excluded.'
        : 'Based on ${usage.days} recorded days. Today is excluded.';
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _duration(usage.averageSeconds),
            style: const TextStyle(
              fontWeight: FontWeight.w900,
              fontSize: 38,
              color: lime,
            ),
          ),
          const Text(
            'Daily average across selected apps',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Text(note, style: const TextStyle(color: muted)),
          const Divider(height: 25),
          for (final app in apps)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Expanded(child: Text(app.name)),
                  Text(
                    _duration((usage.seconds[app.package] ?? 0) ~/ usage.days),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _GuideItem extends StatelessWidget {
  const _GuideItem(this.icon, this.title, this.detail);

  final IconData icon;
  final String title, detail;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 9),
    child: Surface(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        leading: IconTile(icon, highlight: true),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Text(detail),
      ),
    ),
  );
}

class _SetupAppPicker extends StatefulWidget {
  const _SetupAppPicker({required this.apps, required this.selected});

  final Future<List<PhoneApp>> apps;
  final List<Limit> selected;

  @override
  State<_SetupAppPicker> createState() => _SetupAppPickerState();
}

class _SetupAppPickerState extends State<_SetupAppPicker> {
  late final _selected = {
    for (final app in widget.selected)
      app.package: PhoneApp(package: app.package, name: app.name),
  };
  String _query = '';

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SafeArea(
      top: false,
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .68,
        child: Column(
          children: [
            const Text(
              'Choose distractions',
              style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: TextField(
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Search installed apps',
                ),
                onChanged: (value) =>
                    setState(() => _query = value.trim().toLowerCase()),
              ),
            ),
            Expanded(
              child: FutureBuilder<List<PhoneApp>>(
                future: widget.apps,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return const Center(
                      child: Text(
                        'Could not load apps. Close this list and try again.',
                      ),
                    );
                  }
                  final matches = (snapshot.data ?? [])
                      .where((app) => app.name.toLowerCase().contains(_query))
                      .toList();
                  if (matches.isEmpty) {
                    return const Center(child: Text('No matching apps.'));
                  }
                  return ListView.builder(
                    itemCount: matches.length,
                    itemBuilder: (context, index) {
                      final app = matches[index];
                      final icon = app.icon;
                      return CheckboxListTile(
                        value: _selected.containsKey(app.package),
                        title: Text(app.name),
                        secondary: icon == null
                            ? const Icon(Icons.apps)
                            : Image.memory(icon, width: 30, height: 30),
                        onChanged: (selected) => setState(() {
                          if (selected == true) {
                            _selected[app.package] = app;
                          } else {
                            _selected.remove(app.package);
                          }
                        }),
                      );
                    },
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () =>
                      Navigator.pop(context, _selected.values.toList()),
                  child: Text('Done (${_selected.length})'),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
