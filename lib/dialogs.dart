part of 'views.dart';

class WallpaperQuotesDialog extends StatefulWidget {
  const WallpaperQuotesDialog(this.quotes, {super.key});

  final List<String> quotes;

  @override
  State<WallpaperQuotesDialog> createState() => _WallpaperQuotesDialogState();
}

class _WallpaperQuotesDialogState extends State<WallpaperQuotesDialog> {
  final _form = GlobalKey<FormState>();
  late final _text = TextEditingController(text: widget.quotes.join('\n'));

  List<String> get _quotes => _text.text
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Custom quotes'),
    scrollable: true,
    content: Form(
      key: _form,
      child: TextFormField(
        controller: _text,
        minLines: 3,
        maxLines: 8,
        decoration: const InputDecoration(
          labelText: 'One quote per line',
          helperText: 'Clear the list to use FOCOUS quotes.',
        ),
        validator: (_) =>
            _quotes.length > 8 || _quotes.any((quote) => quote.length > 100)
            ? 'Use up to 8 quotes, with 100 characters each.'
            : null,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (_form.currentState!.validate()) Navigator.pop(context, _quotes);
        },
        child: const Text('Save quotes'),
      ),
    ],
  );
}

class GoalsSheet extends StatelessWidget {
  const GoalsSheet({super.key, required this.plan});

  final Plan plan;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.7,
      ),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        children: [
          const SectionTitle('Your goals'),
          if (plan.goal.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.track_changes),
              title: Text(plan.goal),
              subtitle: const Text('Current goal'),
              trailing: IconButton(
                tooltip: 'Archive current goal',
                icon: const Icon(Icons.archive_outlined),
                onPressed: () => Navigator.pop(context, 'archive'),
              ),
            ),
          for (final goal in plan.savedGoals.where((goal) => !goal.archived))
            ListTile(
              leading: const Icon(Icons.layers_outlined),
              title: Text(goal.title.isEmpty ? 'Untitled goal' : goal.title),
              onTap: () => Navigator.pop(context, goal.id),
            ),
          ListTile(
            leading: const Icon(Icons.add),
            title: const Text('Add a goal'),
            onTap: () => Navigator.pop(context, 'new'),
          ),
          if (plan.savedGoals.any((goal) => goal.archived)) ...[
            const Divider(),
            const SectionTitle('Archived goals'),
            for (final goal in plan.savedGoals.where((goal) => goal.archived))
              ListTile(
                leading: const Icon(Icons.unarchive_outlined),
                title: Text(goal.title),
                subtitle: const Text('Tap to restore and open'),
                onTap: () => Navigator.pop(context, goal.id),
              ),
          ],
        ],
      ),
    ),
  );
}

class TemplatesSheet extends StatelessWidget {
  const TemplatesSheet({
    super.key,
    required this.templates,
    required this.canSave,
  });

  final List<WeekTemplate> templates;
  final bool canSave;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.7,
      ),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        children: [
          const SectionTitle('Week templates'),
          ListTile(
            leading: const Icon(Icons.bookmark_add_outlined),
            title: const Text('Save the selected week'),
            enabled: canSave,
            onTap: canSave ? () => Navigator.pop(context, 'save') : null,
          ),
          for (final template in templates)
            ListTile(
              title: Text(template.name),
              subtitle: const Text('Add steps to the selected week'),
              onTap: () => Navigator.pop(context, template.id),
              trailing: IconButton(
                tooltip: 'Remove template',
                icon: const Icon(Icons.delete_outline),
                onPressed: () =>
                    Navigator.pop(context, 'remove:${template.id}'),
              ),
            ),
        ],
      ),
    ),
  );
}

class TemplateNameDialog extends StatefulWidget {
  const TemplateNameDialog({super.key});

  @override
  State<TemplateNameDialog> createState() => _TemplateNameDialogState();
}

class _TemplateNameDialogState extends State<TemplateNameDialog> {
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Save week template'),
    content: TextField(
      controller: _name,
      autofocus: true,
      maxLength: 60,
      onChanged: (_) => setState(() {}),
      decoration: const InputDecoration(labelText: 'Template name'),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _name.text.trim().isEmpty
            ? null
            : () => Navigator.pop(context, _name.text.trim()),
        child: const Text('Save'),
      ),
    ],
  );
}

class GoalDialog extends StatefulWidget {
  const GoalDialog({super.key, required this.goal, required this.reason});
  final String goal, reason;

  @override
  State<GoalDialog> createState() => _GoalDialogState();
}

class _GoalDialogState extends State<GoalDialog> {
  final _form = GlobalKey<FormState>();
  late final _goal = TextEditingController(text: widget.goal);
  late final _reason = TextEditingController(text: widget.reason);

  @override
  void dispose() {
    _goal.dispose();
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Set your target'),
    scrollable: true,
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            controller: _goal,
            autofocus: true,
            maxLength: 80,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Target',
              hintText: 'Publish my first video',
            ),
            validator: (value) =>
                (value ?? '').trim().isEmpty ? 'Enter a target.' : null,
          ),
          const SizedBox(height: 5),
          TextFormField(
            controller: _reason,
            maxLength: 140,
            maxLines: 2,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Why it matters (optional)',
            ),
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
            Navigator.pop(context, (_goal.text.trim(), _reason.text.trim()));
          }
        },
        child: const Text('Save target'),
      ),
    ],
  );
}

typedef StepDraft = ({
  String title,
  DateTime day,
  int? startMinute,
  int durationMinutes,
  StepReminder reminder,
  StepRepeat repeat,
  DateTime? repeatUntil,
  bool trackHabit,
});

class StepDialog extends StatefulWidget {
  const StepDialog({
    super.key,
    required this.step,
    this.series,
    required this.day,
    required this.smaller,
    required this.android,
    required this.device,
    required this.status,
  });

  final Step? step;
  final StepSeries? series;
  final DateTime day;
  final bool smaller, android;
  final FocousDevice device;
  final DeviceStatus status;

  @override
  State<StepDialog> createState() => _StepDialogState();
}

class _StepDialogState extends State<StepDialog> with WidgetsBindingObserver {
  final _form = GlobalKey<FormState>();
  late DateTime _day = widget.day;
  late StepRepeat _repeat = widget.series?.repeat ?? StepRepeat.once;
  late bool _trackHabit = widget.series?.template.habitId != null;
  late DateTime? _repeatUntil = widget.series?.until == null
      ? null
      : DateTime.parse(widget.series!.until!);
  late int? _minute = widget.smaller ? null : widget.step?.startMinute;
  late StepReminder _reminder = widget.smaller
      ? StepReminder.off
      : (widget.step?.reminder ?? StepReminder.off);
  late DeviceStatus _status = widget.status;
  bool _saving = false;
  late final _text = TextEditingController(
    text: widget.smaller ? '' : (widget.step?.title ?? ''),
  );
  late final _minutes = TextEditingController(
    text: (widget.step?.durationMinutes ?? 30).toString(),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _text.dispose();
    _minutes.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    try {
      final status = await widget.device.status();
      if (mounted) setState(() => _status = status);
    } catch (_) {}
  }

  Future<void> _openPermission(String name) async {
    try {
      await widget.device.openPermission(name);
      await _refresh();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Open device settings to change this permission.'),
          ),
        );
      }
    }
  }

  Future<void> _pickDate() async {
    final today = calendarDay(DateTime.now());
    final last = calendarDay(today, 365);
    final result = await showDatePicker(
      context: context,
      firstDate: _day.isBefore(today) ? _day : today,
      initialDate: _day,
      lastDate: _day.isAfter(last) ? _day : last,
    );
    if (result != null && mounted) {
      setState(() {
        _day = result;
        if (_repeatUntil?.isBefore(_firstOccurrence) == true) {
          _repeatUntil = _firstOccurrence;
        }
      });
    }
  }

  Future<void> _pickTime() async {
    final start = _minute;
    final time = await showTimePicker(
      context: context,
      initialTime: start == null
          ? TimeOfDay.now()
          : TimeOfDay(hour: start ~/ 60, minute: start % 60),
    );
    if (time != null && mounted) {
      setState(() => _minute = time.hour * 60 + time.minute);
    }
  }

  Widget _permission(String text, String action, String key) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(text, style: const TextStyle(color: muted)),
        TextButton(onPressed: () => _openPermission(key), child: Text(action)),
      ],
    ),
  );

  DateTime get _firstOccurrence =>
      _repeat == StepRepeat.weekdays &&
          widget.series == null &&
          _day.weekday > DateTime.friday
      ? calendarDay(_day, 8 - _day.weekday)
      : _day;

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final minute = _minute;
    final day = _firstOccurrence;
    final reminder = minute == null ? StepReminder.off : _reminder;
    final draft = (
      title: _text.text.trim(),
      day: day,
      startMinute: minute,
      durationMinutes: int.parse(_minutes.text),
      reminder: reminder,
      repeat: _repeat,
      repeatUntil: _repeatUntil,
      trackHabit: _repeat != StepRepeat.once && _trackHabit,
    );
    if (!widget.android && minute != null && reminder != StepReminder.off) {
      final starts = DateTime(
        day.year,
        day.month,
        day.day,
        minute ~/ 60,
        minute % 60,
      );
      if ((_repeat != StepRepeat.once ||
              starts
                  .add(const Duration(minutes: 15))
                  .isAfter(DateTime.now())) &&
          (!_status.notifications ||
              (reminder == StepReminder.hard &&
                  !_status.systemAlarmsAuthorized))) {
        setState(() => _saving = true);
        await _openPermission(
          reminder == StepReminder.hard
              ? 'prepareHardReminder'
              : 'prepareStepReminder',
        );
        if (!mounted) return;
        if (!_status.notifications) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Allow FOCOUS notifications in iPhone Settings to receive step alerts.',
              ),
            ),
          );
        }
      }
    }
    Navigator.pop<StepDraft>(context, draft);
  }

  Future<void> _pickRepeatUntil() async {
    final today = calendarDay(DateTime.now());
    final base = _firstOccurrence.isAfter(today) ? _firstOccurrence : today;
    final initial = _repeatUntil ?? calendarDay(base, 27);
    final last = DateTime(base.year + 20, 12, 31);
    final result = await showDatePicker(
      context: context,
      firstDate: _firstOccurrence,
      initialDate: initial,
      lastDate: initial.isAfter(last) ? initial : last,
    );
    if (result != null && mounted) setState(() => _repeatUntil = result);
  }

  @override
  Widget build(BuildContext context) {
    final time = _minute;
    final hasReminder = time != null && _reminder != StepReminder.off;
    return AlertDialog(
      title: Text(
        widget.series != null
            ? 'Edit series'
            : widget.smaller
            ? 'Make it smaller'
            : widget.step == null
            ? 'Add a step'
            : 'Edit step',
      ),
      scrollable: true,
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.smaller) ...[
              const Text('Choose an easier first action you can start today.'),
              const SizedBox(height: 12),
            ],
            TextFormField(
              controller: _text,
              maxLength: 140,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Next step',
                hintText: 'Morning run',
              ),
              validator: (value) =>
                  (value ?? '').trim().isEmpty ? 'Enter a step.' : null,
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.calendar_today_outlined),
              title: Text(widget.series == null ? 'Date' : 'Series starts'),
              subtitle: Text(
                MaterialLocalizations.of(context).formatMediumDate(_day),
              ),
              onTap: widget.series == null ? _pickDate : null,
            ),
            if (widget.series != null)
              const Text(
                'Changes apply from today. Completed, started and moved steps keep their details.',
              ),
            if (widget.step == null || widget.series != null) ...[
              DropdownButtonFormField<StepRepeat>(
                initialValue: _repeat,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Repeat'),
                items: [
                  for (final repeat in StepRepeat.values)
                    if (widget.series == null || repeat != StepRepeat.once)
                      DropdownMenuItem(
                        value: repeat,
                        child: Text(repeat.label),
                      ),
                ],
                onChanged: (repeat) => setState(() {
                  _repeat = repeat ?? StepRepeat.once;
                  if (_repeatUntil?.isBefore(_firstOccurrence) == true) {
                    _repeatUntil = _firstOccurrence;
                  }
                }),
              ),
              if (_repeat == StepRepeat.weekdays &&
                  widget.series == null &&
                  _day.weekday > DateTime.friday)
                const Text('Your first step will be on Monday.'),
              if (_repeat != StepRepeat.once)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.event_repeat_outlined),
                  title: const Text('Repeat through'),
                  subtitle: Text(
                    _repeatUntil == null
                        ? 'No end date'
                        : MaterialLocalizations.of(
                            context,
                          ).formatFullDate(_repeatUntil!),
                  ),
                  trailing: _repeatUntil == null
                      ? null
                      : IconButton(
                          tooltip: 'Remove end date',
                          icon: const Icon(Icons.clear),
                          onPressed: () => setState(() => _repeatUntil = null),
                        ),
                  onTap: _pickRepeatUntil,
                ),
              if (_repeat != StepRepeat.once)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _trackHabit,
                  title: const Text('Track as a habit'),
                  subtitle: const Text(
                    'Complete each step on its scheduled day to build a streak. Late completions still appear in your history.',
                  ),
                  onChanged: (value) => setState(() => _trackHabit = value),
                ),
            ],
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.schedule_outlined),
              title: const Text('Start time'),
              subtitle: Text(
                time == null
                    ? 'Any time'
                    : TimeOfDay(
                        hour: time ~/ 60,
                        minute: time % 60,
                      ).format(context),
              ),
              trailing: time == null
                  ? null
                  : IconButton(
                      tooltip: 'Clear start time',
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() {
                        _minute = null;
                        _reminder = StepReminder.off;
                      }),
                    ),
              onTap: _pickTime,
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _minutes,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(3),
              ],
              decoration: const InputDecoration(
                labelText: 'Duration',
                suffixText: 'min',
              ),
              validator: (value) {
                final minutes = int.tryParse(value ?? '') ?? 0;
                return minutes < 1 || minutes > 720
                    ? 'Enter 1 to 720 minutes.'
                    : null;
              },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<StepReminder>(
              key: ValueKey(_reminder),
              initialValue: _reminder,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Step reminder'),
              items: StepReminder.values
                  .map(
                    (choice) => DropdownMenuItem(
                      value: choice,
                      child: Text(choice.label),
                    ),
                  )
                  .toList(),
              onChanged: time == null
                  ? null
                  : (choice) {
                      if (choice != null) setState(() => _reminder = choice);
                    },
            ),
            if (time == null) ...[
              const SizedBox(height: 8),
              const Text(
                'Pick a start time to set reminders.',
                style: TextStyle(color: muted),
              ),
            ],
            if (!_status.timerAlerts && (!hasReminder || _status.notifications))
              _permission(
                'Allow notifications to hear when your focus timer finishes.',
                'Enable notifications',
                widget.android ? 'timerAlerts' : 'notifications',
              ),
            if (!hasReminder && widget.android && !_status.exactAlarms)
              _permission(
                'Android may delay the timer alert without precise timing.',
                'Enable precise timing',
                'exactAlarms',
              ),
            if (hasReminder) ...[
              const SizedBox(height: 8),
              Text(
                _reminder == StepReminder.hard
                    ? widget.android
                          ? _status.notifications && _status.alarmControls
                                ? 'Pings 10 minutes before and after. At 15 minutes, it rings and vibrates until you start or dismiss. Dismissing shows a 10-second message.'
                                : 'Ringing is off until alarm controls are available. A pop-up can still appear if allowed.'
                          : _status.systemAlarmsAuthorized
                          ? 'Alerts 15 minutes before and at the start. An alarm rings 15 minutes after if you haven’t started.'
                          : 'Alerts 15 minutes before and at the start. An urgent notification follows 15 minutes after if you haven’t started. On iOS 26 or later, allow alarms to hear it ring.'
                    : widget.android
                    ? 'Pings 10 minutes before and after. A motivational prompt follows at 15 minutes.'
                    : 'Alerts 15 minutes before and at the start. A motivational notification follows 15 minutes after if you haven’t started.',
                style: const TextStyle(color: muted),
              ),
              if (!_status.notifications)
                _permission(
                  widget.android && _reminder == StepReminder.hard
                      ? 'Allow notifications for the pings and the alarm controls on your lock screen.'
                      : 'Allow notifications to receive step alerts.',
                  'Enable notifications',
                  'notifications',
                ),
              if (!widget.android && _status.notificationsInSummary)
                const Text(
                  'iOS can delay these alerts in Scheduled Summary. In iPhone Settings, set FOCOUS notifications to Immediate Delivery.',
                  style: TextStyle(color: muted),
                ),
              if (widget.android && _status.notifications && !_status.stepPings)
                _permission(
                  'Scheduled step pings are muted.',
                  'Enable step reminders',
                  'stepPings',
                ),
              if (widget.android &&
                  _status.notifications &&
                  _reminder == StepReminder.hard &&
                  !_status.alarmControls)
                _permission(
                  'Allow alarm controls so you can stop a ringing reminder.',
                  'Enable hard alarms',
                  'alarmControls',
                ),
              if (!widget.android &&
                  _reminder == StepReminder.hard &&
                  _status.systemAlarmsAvailable &&
                  !_status.systemAlarmsAuthorized)
                _permission(
                  'Allow alarms to ring when a hard reminder reaches 15 minutes.',
                  'Allow alarms',
                  'systemAlarms',
                ),
              if (widget.android && !_status.exactAlarms)
                _permission(
                  'Allow exact alarms for on-time alerts. Without access, Android can delay them.',
                  'Enable precise timing',
                  'exactAlarms',
                ),
              if (widget.android && !_status.overlay)
                _permission(
                  'Display over apps lets FOCOUS show the final prompt while another app is open.',
                  'Enable pop-ups',
                  'overlay',
                ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(
            widget.series != null
                ? 'Save series'
                : widget.smaller
                ? 'Save smaller step'
                : 'Save step',
          ),
        ),
      ],
    );
  }
}

class StepQuoteDialog extends StatefulWidget {
  const StepQuoteDialog({
    super.key,
    required this.step,
    required this.hard,
    this.motivation = '',
  });
  final String motivation;
  final Step step;
  final bool hard;

  @override
  State<StepQuoteDialog> createState() => _StepQuoteDialogState();
}

class _StepQuoteDialogState extends State<StepQuoteDialog> {
  late int _left = widget.hard ? 10 : 0;
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    if (widget.hard) {
      _clock = Timer.periodic(const Duration(seconds: 1), (clock) {
        setState(() => _left--);
        if (_left == 0) clock.cancel();
      });
    }
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _left == 0,
    child: AlertDialog(
      scrollable: true,
      title: Text(
        widget.hard ? 'Start today.' : 'There’s still time to start.',
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.hard
                ? 'Putting it off won’t make it easier. Start the work you promised yourself.'
                : 'You can start again from right here. One small action is enough to get moving.',
          ),
          const SizedBox(height: 12),
          Text(
            widget.step.title,
            style: const TextStyle(color: lime, fontWeight: FontWeight.w700),
          ),
          if (widget.motivation.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(widget.motivation),
          ],
          if (_left > 0) ...[
            const SizedBox(height: 16),
            Text(
              'Actions available in $_left seconds',
              style: const TextStyle(color: muted),
            ),
          ],
        ],
      ),
      actions: _left > 0
          ? const []
          : [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Close'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Start step'),
              ),
            ],
    ),
  );
}

class LimitDialog extends StatefulWidget {
  const LimitDialog({super.key, required this.name, this.current});
  final String name;
  final int? current;

  @override
  State<LimitDialog> createState() => _LimitDialogState();
}

class _LimitDialogState extends State<LimitDialog> {
  final _form = GlobalKey<FormState>();
  late final _minutes = TextEditingController(text: '${widget.current ?? 30}');

  @override
  void dispose() {
    _minutes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Limit ${widget.name}'),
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
                    onPressed: () => _minutes.text = '$minutes',
                    child: Text('$minutes min'),
                  ),
                ),
            ],
          ),
          TextFormField(
            controller: _minutes,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(3),
            ],
            decoration: const InputDecoration(labelText: 'Minutes per day'),
            validator: (value) {
              final minutes = int.tryParse(value ?? '') ?? 0;
              return minutes < 1 || minutes > 720
                  ? 'Enter 1 to 720 minutes.'
                  : null;
            },
          ),
          if (widget.current != null)
            TextButton.icon(
              onPressed: () => Navigator.pop(context, 0),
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
          if (_form.currentState!.validate()) {
            Navigator.pop(context, int.parse(_minutes.text));
          }
        },
        child: const Text('Save limit'),
      ),
    ],
  );
}

class PhoneAppSheet extends StatefulWidget {
  const PhoneAppSheet({super.key, required this.apps});
  final Future<List<PhoneApp>> apps;

  @override
  State<PhoneAppSheet> createState() => _PhoneAppSheetState();
}

class _PhoneAppSheetState extends State<PhoneAppSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: math.min(
          600,
          MediaQuery.sizeOf(context).height *
              (MediaQuery.viewInsetsOf(context).bottom > 0 ? .45 : .65),
        ),
        child: Column(
          children: [
            const Text(
              'Choose an app',
              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 23),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 13, 18, 8),
              child: TextField(
                decoration: const InputDecoration(
                  hintText: 'Search installed apps',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (query) =>
                    setState(() => _query = query.toLowerCase().trim()),
              ),
            ),
            Expanded(
              child: FutureBuilder<List<PhoneApp>>(
                future: widget.apps,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return const Center(child: Text('Unable to load apps.'));
                  }
                  if (!snapshot.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final apps = snapshot.data!
                      .where(
                        (app) =>
                            app.name.toLowerCase().contains(_query) ||
                            app.package.toLowerCase().contains(_query),
                      )
                      .toList();
                  if (apps.isEmpty) {
                    return const Center(child: Text('No matching apps.'));
                  }
                  return ListView.builder(
                    itemCount: apps.length,
                    itemBuilder: (context, index) {
                      final app = apps[index];
                      return ListTile(
                        title: Text(app.name),
                        leading: app.icon == null
                            ? const IconTile(Icons.apps)
                            : Image.memory(app.icon!, width: 35, height: 35),
                        trailing: const Icon(Icons.add),
                        onTap: () => Navigator.pop(context, app),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class ReviewSheet extends StatelessWidget {
  const ReviewSheet({
    super.key,
    required this.completed,
    required this.total,
    required this.due,
    required this.canCarry,
    this.goalTitles = const {},
    this.laterToday = 0,
  });
  final int completed, total;
  final List<Step> due;
  final bool canCarry;
  final Map<String, String> goalTitles;
  final int laterToday;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .72,
      ),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 3, 20, 22),
        children: [
          const Text(
            'Weekly check-in',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 7),
          Text(
            '$completed of $total ${total == 1 ? 'step' : 'steps'} completed this week.',
            style: const TextStyle(color: muted),
          ),
          const SizedBox(height: 12),
          if (goalTitles.isNotEmpty)
            const Text(
              'Across all active goals',
              style: TextStyle(color: muted),
            ),
          if (laterToday > 0)
            Text(
              '$laterToday scheduled for later today. Finish these too to earn your break.',
            ),
          if (due.isEmpty && laterToday == 0)
            const Text('You have no unfinished steps due.')
          else if (due.isNotEmpty) ...[
            const Text('Choose a small step to get moving again.'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton(
                  onPressed: () => Navigator.pop(context, (
                    action: 'start',
                    step: due.first,
                  )),
                  child: const Text('Start 5 minutes'),
                ),
                OutlinedButton(
                  onPressed: () => Navigator.pop(context, (
                    action: 'smaller',
                    step: due.first,
                  )),
                  child: const Text('Make next step smaller'),
                ),
                if (canCarry)
                  OutlinedButton.icon(
                    onPressed: () => Navigator.pop(context, (
                      action: 'carry',
                      step: null as Step?,
                    )),
                    icon: const Icon(Icons.event_available_outlined),
                    label: const Text('Move unfinished tasks to tomorrow'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            for (final step in due)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const IconTile(Icons.arrow_forward),
                title: Text(step.title),
                subtitle: goalTitles[step.id] == null
                    ? null
                    : Text(goalTitles[step.id]!),
                trailing: const Icon(Icons.chevron_right),
                onTap: () =>
                    Navigator.pop(context, (action: 'open', step: step)),
              ),
          ],
        ],
      ),
    ),
  );
}
