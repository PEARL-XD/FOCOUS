part of 'views.dart';

class WebsiteListDialog extends StatefulWidget {
  const WebsiteListDialog(this.websites, {super.key, this.extraBrowsers});
  final bool? extraBrowsers;

  final List<String> websites;

  @override
  State<WebsiteListDialog> createState() => _WebsiteListDialogState();
}

class _WebsiteListDialogState extends State<WebsiteListDialog> {
  final _form = GlobalKey<FormState>();
  late bool _extra = widget.extraBrowsers ?? false;
  late final _text = TextEditingController(text: widget.websites.join('\n'));

  Iterable<String> get _entries => _text.text
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Websites to block'),
    scrollable: true,
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            controller: _text,
            minLines: 3,
            maxLines: 8,
            keyboardType: TextInputType.multiline,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'One website per line',
              hintText: 'instagram.com\nreddit.com',
            ),
            validator: (_) {
              if (_entries.length > 50) return 'Enter up to 50 websites.';
              final invalid = _entries
                  .where((entry) => websiteDomain(entry) == null)
                  .firstOrNull;
              return invalid == null
                  ? null
                  : 'Enter a website domain or URL on each line.';
            },
          ),
          if (widget.extraBrowsers != null)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Also check Chrome Beta, Brave and Edge'),
              subtitle: const Text(
                'Use Accessibility to check visible addresses on this phone. Coverage depends on the browser version. FOCOUS never saves your browsing history.',
              ),
              value: _extra,
              onChanged: (value) => setState(() => _extra = value),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (_form.currentState!.validate()) {
            Navigator.pop(context, (
              _entries.map(websiteDomain).whereType<String>().toSet().toList(),
              _extra,
            ));
          }
        },
        child: const Text('Save websites'),
      ),
    ],
  );
}

class TaskLockDialog extends StatefulWidget {
  const TaskLockDialog({
    super.key,
    required this.steps,
    required this.apps,
    this.current,
  });

  final List<Step> steps;
  final List<Limit> apps;
  final TaskLock? current;

  @override
  State<TaskLockDialog> createState() => _TaskLockDialogState();
}

class _TaskLockDialogState extends State<TaskLockDialog> {
  late String _stepId =
      widget.steps.any((step) => step.id == widget.current?.stepId)
      ? widget.current!.stepId
      : widget.steps.first.id;
  late final _apps = {
    for (final app in widget.apps)
      if (widget.current?.apps.contains(app.package) ?? true) app.package,
  };

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Finish the task first'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Blocking starts now and ends when you mark the selected step done. Daily limits and focus blocks still apply.',
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _stepId,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Step to finish'),
          items: [
            for (final step in widget.steps)
              DropdownMenuItem(
                value: step.id,
                child: Text(
                  '${step.title} · ${step.day}',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (id) {
            if (id != null) setState(() => _stepId = id);
          },
        ),
        if (widget.apps.isNotEmpty)
          _RuleAppChoices(
            apps: widget.apps,
            selected: _apps,
            onChanged: (id, selected) {
              setState(() {
                if (selected) {
                  _apps.add(id);
                } else {
                  _apps.remove(id);
                }
              });
            },
          ),
      ],
    ),
    actions: [
      if (widget.current != null)
        TextButton(
          onPressed: () => Navigator.pop(context, (lock: null as TaskLock?)),
          child: const Text('End lock'),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: widget.apps.isNotEmpty && _apps.isEmpty
            ? null
            : () => Navigator.pop(context, (
                lock: TaskLock(_stepId, apps: Set.of(_apps)),
              )),
        child: const Text('Lock until done'),
      ),
    ],
  );
}

const _pauseOptions = {
  0: 'Off',
  15: '15 seconds',
  30: '30 seconds',
  60: '1 minute',
  300: '5 minutes',
};

class ProtectionChangeDialog extends StatefulWidget {
  const ProtectionChangeDialog(this.seconds, {this.consequence, super.key});

  final int seconds;
  final String? consequence;

  @override
  State<ProtectionChangeDialog> createState() => _ProtectionChangeDialogState();
}

class _ProtectionChangeDialogState extends State<ProtectionChangeDialog> {
  late final _deadline = DateTime.now().add(Duration(seconds: widget.seconds));
  late int _remaining = widget.seconds;
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    final deadline = _deadline;
    _clock = Timer.periodic(const Duration(milliseconds: 250), (timer) {
      final remaining =
          (deadline.difference(DateTime.now()).inMilliseconds / 1000).ceil();
      if (remaining <= 0) timer.cancel();
      if (remaining != _remaining) setState(() => _remaining = remaining);
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Change active protection?'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.consequence case final consequence?) ...[
          Text(consequence),
          const SizedBox(height: 8),
        ],
        Text(
          _remaining > 0
              ? 'Your current rules stay active. You can continue in $_remaining s.'
              : 'Your current rules stay active until you confirm.',
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _remaining > 0 ? null : () => Navigator.pop(context, true),
        child: const Text('Continue'),
      ),
    ],
  );
}

class QuickFocusDialog extends StatefulWidget {
  const QuickFocusDialog(this.apps, {super.key});

  final List<Limit> apps;

  @override
  State<QuickFocusDialog> createState() => _QuickFocusDialogState();
}

class _QuickFocusDialogState extends State<QuickFocusDialog> {
  late final _selected = widget.apps.map((app) => app.package).toSet();
  int _minutes = 25;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Start a focus block'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        DropdownButtonFormField<int>(
          initialValue: _minutes,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Duration'),
          items: [
            for (final minutes in [15, 25, 45, 60, 90])
              DropdownMenuItem(value: minutes, child: Text('$minutes minutes')),
          ],
          onChanged: (value) => setState(() => _minutes = value ?? 25),
        ),
        for (final app in widget.apps)
          CheckboxListTile(
            title: Text(app.name),
            contentPadding: EdgeInsets.zero,
            value: _selected.contains(app.package),
            onChanged: (selected) => setState(() {
              if (selected == true) {
                _selected.add(app.package);
              } else {
                _selected.remove(app.package);
              }
            }),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _selected.isEmpty
            ? null
            : () => Navigator.pop(
                context,
                QuickFocus(
                  until: DateTime.now()
                      .add(Duration(minutes: _minutes))
                      .millisecondsSinceEpoch,
                  apps: Set.of(_selected),
                ),
              ),
        child: const Text('Start focus block'),
      ),
    ],
  );
}

class AppProtectionDialog extends StatefulWidget {
  const AppProtectionDialog({
    super.key,
    required this.app,
    required this.defaultMode,
    required this.existing,
  });

  final Limit app;
  final FocusMode defaultMode;
  final bool existing;

  @override
  State<AppProtectionDialog> createState() => _AppProtectionDialogState();
}

class _AppProtectionDialogState extends State<AppProtectionDialog> {
  final _form = GlobalKey<FormState>();
  late final _weekday = TextEditingController(
    text: widget.app.minutes.toString(),
  );
  late final _weekend = TextEditingController(
    text: widget.app.weekendMinutes?.toString() ?? '',
  );
  late FocusMode? _mode = widget.app.mode;
  late final _nudge = TextEditingController(text: widget.app.nudgeText);
  late int _interval = widget.app.nudgeMinutes;
  late bool _early = widget.app.earlyNudge;
  late bool _firm = widget.app.firmNudge;
  late bool _openingPause = widget.app.openingPause;

  @override
  void dispose() {
    _weekday.dispose();
    _weekend.dispose();
    _nudge.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Limit ${widget.app.name}'),
    scrollable: true,
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              for (final minutes in [15, 30, 60])
                Expanded(
                  child: TextButton(
                    onPressed: () => _weekday.text = '$minutes',
                    child: Text('$minutes min'),
                  ),
                ),
            ],
          ),
          _BudgetFields(weekday: _weekday, weekend: _weekend),
          const SizedBox(height: 12),
          DropdownButtonFormField<FocusMode>(
            key: ValueKey(_mode),
            initialValue: _mode,
            isExpanded: true,
            hint: Text('Use default (${widget.defaultMode.label})'),
            onChanged: (value) => setState(() => _mode = value),
            decoration: const InputDecoration(labelText: 'App mode'),
            items: [
              DropdownMenuItem(
                child: Text('Use default (${widget.defaultMode.label})'),
              ),
              for (final mode in FocusMode.values)
                DropdownMenuItem(value: mode, child: Text(mode.label)),
            ],
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _openingPause,
            title: const Text('Pause before opening'),
            subtitle: const Text(
              'Start your next step or use the app for 2 minutes. Requires display over other apps.',
            ),
            onChanged: (value) => setState(() => _openingPause = value),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _nudge,
            maxLength: 100,
            decoration: const InputDecoration(
              labelText: 'Personal reminder (optional)',
            ),
          ),
          DropdownButtonFormField<int>(
            initialValue: _interval,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'While using the app'),
            items: [
              for (final minutes in [0, 5, 10, 15, 20, 30])
                DropdownMenuItem(
                  value: minutes,
                  child: Text(
                    minutes == 0
                        ? 'No timed check-ins'
                        : 'Every $minutes minutes',
                  ),
                ),
            ],
            onChanged: (minutes) => setState(() => _interval = minutes ?? 10),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _early,
            title: const Text('Nudge on opening'),
            onChanged: (value) => setState(() => _early = value),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _firm,
            title: const Text('Firm wording'),
            onChanged: (value) => setState(() => _firm = value),
          ),
          if (widget.existing)
            TextButton.icon(
              onPressed: () => Navigator.pop(context, (value: null as Limit?)),
              icon: const Icon(Icons.delete_outline),
              label: const Text('Remove limit'),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.pop(context, (
            value: Limit(
              package: widget.app.package,
              name: widget.app.name,
              minutes: int.parse(_weekday.text),
              weekendMinutes: int.tryParse(_weekend.text),
              mode: _mode,
              nudgeText: _nudge.text.trim(),
              nudgeMinutes: _interval,
              earlyNudge: _early,
              firmNudge: _firm,
              openingPause: _openingPause,
            ),
          ));
        },
        child: const Text('Save limit'),
      ),
    ],
  );
}

class SharedBudgetDialog extends StatefulWidget {
  const SharedBudgetDialog({super.key, required this.apps, this.current});

  final List<Limit> apps;
  final SharedBudget? current;

  @override
  State<SharedBudgetDialog> createState() => _SharedBudgetDialogState();
}

class _SharedBudgetDialogState extends State<SharedBudgetDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.current?.name ?? '');
  late final _weekday = TextEditingController(
    text: (widget.current?.minutes ?? 30).toString(),
  );
  late final _weekend = TextEditingController(
    text: widget.current?.weekendMinutes?.toString() ?? '',
  );
  late final _apps = {...?widget.current?.apps};

  // Removing a limit can leave a saved budget with one remaining member.
  // That cap still applies and must be editable without adding another app.
  bool get _keepingLastApp {
    final previous = widget.current?.apps;
    return previous != null &&
        previous.length == 1 &&
        _apps.length == 1 &&
        _apps.contains(previous.single);
  }

  @override
  void dispose() {
    _name.dispose();
    _weekday.dispose();
    _weekend.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(
      widget.current == null ? 'Add shared budget' : 'Edit shared budget',
    ),
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _RuleName(
            controller: _name,
            label: 'Budget name',
            hint: 'Social apps',
          ),
          const SizedBox(height: 12),
          _BudgetFields(weekday: _weekday, weekend: _weekend),
          const SizedBox(height: 12),
          Text(
            _keepingLastApp
                ? 'This budget still applies to the remaining app. Add another app to share it again.'
                : widget.apps.length < 2
                ? 'Add limits for at least two available apps in Focus to use this budget.'
                : 'Choose at least two apps. Their usage adds up across the day. Individual limits still apply.',
          ),
          _RuleAppChoices(
            apps: widget.apps,
            selected: _apps,
            onChanged: (id, selected) => setState(() {
              selected ? _apps.add(id) : _apps.remove(id);
            }),
          ),
          if (widget.current != null)
            TextButton(
              onPressed: () =>
                  Navigator.pop(context, (value: null as SharedBudget?)),
              child: const Text('Remove shared budget'),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _apps.length < 2 && !_keepingLastApp
            ? null
            : () {
                if (!_form.currentState!.validate()) return;
                Navigator.pop(context, (
                  value: SharedBudget(
                    id:
                        widget.current?.id ??
                        DateTime.now().microsecondsSinceEpoch.toString(),
                    name: _name.text.trim(),
                    minutes: int.parse(_weekday.text),
                    weekendMinutes: int.tryParse(_weekend.text),
                    apps: Set.of(_apps),
                  ),
                ));
              },
        child: const Text('Save budget'),
      ),
    ],
  );
}

class FocusBlockDialog extends StatefulWidget {
  const FocusBlockDialog({super.key, required this.apps, this.current});

  final List<Limit> apps;
  final FocusBlock? current;

  @override
  State<FocusBlockDialog> createState() => _FocusBlockDialogState();
}

class _FocusBlockDialogState extends State<FocusBlockDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.current?.name ?? '');
  late final _days = {
    ...(widget.current?.days ?? {1, 2, 3, 4, 5}),
  };
  late final _apps = {...?widget.current?.apps};
  late int _start = widget.current?.startMinute ?? 9 * 60;
  late int _end = widget.current?.endMinute ?? 11 * 60;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pickTime(bool start) async {
    final value = await showTimePicker(
      context: context,
      initialTime: _timeOfDay(start ? _start : _end),
    );
    if (!mounted || value == null) return;
    final minute = value.hour * 60 + value.minute;
    setState(() {
      if (start) {
        _start = minute;
      } else {
        _end = minute;
      }
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(
      widget.current == null ? 'Add focus block' : 'Edit focus block',
    ),
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _RuleName(controller: _name, label: 'Block name', hint: 'Deep work'),
          const SizedBox(height: 12),
          Wrap(
            spacing: 7,
            children: [
              for (var day = 1; day <= _ruleDays.length; day++)
                FilterChip(
                  label: Text(_ruleDays[day - 1]),
                  selected: _days.contains(day),
                  onSelected: (selected) => setState(() {
                    selected ? _days.add(day) : _days.remove(day);
                  }),
                ),
            ],
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Starts'),
            trailing: Text(_timeOfDay(_start).format(context)),
            onTap: () => _pickTime(true),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Ends'),
            trailing: Text(_timeOfDay(_end).format(context)),
            onTap: () => _pickTime(false),
          ),
          Text(
            _start == _end
                ? 'Choose different start and end times.'
                : _end < _start
                ? 'Ends the next day. Selected apps are blocked during this window.'
                : 'Selected apps are blocked during this window.',
          ),
          _RuleAppChoices(
            apps: widget.apps,
            selected: _apps,
            onChanged: (id, selected) => setState(() {
              selected ? _apps.add(id) : _apps.remove(id);
            }),
          ),
          if (widget.current != null)
            TextButton(
              onPressed: () =>
                  Navigator.pop(context, (value: null as FocusBlock?)),
              child: const Text('Remove focus block'),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _start == _end || _days.isEmpty || _apps.isEmpty
            ? null
            : () {
                if (!_form.currentState!.validate()) return;
                Navigator.pop(context, (
                  value: FocusBlock(
                    id:
                        widget.current?.id ??
                        DateTime.now().microsecondsSinceEpoch.toString(),
                    name: _name.text.trim(),
                    days: Set.of(_days),
                    startMinute: _start,
                    endMinute: _end,
                    apps: Set.of(_apps),
                  ),
                ));
              },
        child: const Text('Save focus block'),
      ),
    ],
  );
}

const _ruleDays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

TimeOfDay _timeOfDay(int minute) =>
    TimeOfDay(hour: minute ~/ 60, minute: minute % 60);

class _RuleName extends StatelessWidget {
  const _RuleName({
    required this.controller,
    required this.label,
    required this.hint,
  });

  final TextEditingController controller;
  final String label, hint;

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: controller,
    textCapitalization: TextCapitalization.sentences,
    inputFormatters: [LengthLimitingTextInputFormatter(40)],
    decoration: InputDecoration(labelText: label, hintText: hint),
    validator: (name) => (name ?? '').trim().isEmpty ? 'Enter a name.' : null,
  );
}

class _BudgetFields extends StatelessWidget {
  const _BudgetFields({required this.weekday, required this.weekend});

  final TextEditingController weekday, weekend;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      _field(weekday, 'Weekday minutes'),
      const SizedBox(height: 8),
      _field(weekend, 'Weekend minutes', optional: true),
    ],
  );

  Widget _field(
    TextEditingController controller,
    String label, {
    bool optional = false,
  }) => TextFormField(
    controller: controller,
    keyboardType: TextInputType.number,
    inputFormatters: [
      FilteringTextInputFormatter.digitsOnly,
      LengthLimitingTextInputFormatter(3),
    ],
    decoration: InputDecoration(
      labelText: label,
      hintText: optional ? 'Same as weekdays' : null,
    ),
    validator: (value) {
      if (optional && (value ?? '').isEmpty) return null;
      final minutes = int.tryParse(value ?? '') ?? 0;
      return minutes < 1 || minutes > 720 ? 'Enter 1 to 720 minutes.' : null;
    },
  );
}

class _RuleAppChoices extends StatelessWidget {
  const _RuleAppChoices({
    required this.apps,
    required this.selected,
    required this.onChanged,
  });

  final List<Limit> apps;
  final Set<String> selected;
  final void Function(String, bool) onChanged;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final app in apps)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(app.name),
          value: selected.contains(app.package),
          onChanged: (value) => onChanged(app.package, value == true),
        ),
    ],
  );
}
