part of 'views.dart';

const _pauseOptions = {
  0: 'Off',
  15: '15 seconds',
  30: '30 seconds',
  60: '1 minute',
  300: '5 minutes',
};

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

  @override
  void dispose() {
    _weekday.dispose();
    _weekend.dispose();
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
          const Text(
            'Choose at least two apps. Their usage adds up across the day. Individual limits still apply.',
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
        onPressed: _apps.length < 2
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
