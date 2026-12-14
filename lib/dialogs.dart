part of 'views.dart';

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
});

class StepDialog extends StatefulWidget {
  const StepDialog({
    super.key,
    required this.step,
    required this.day,
    required this.smaller,
    required this.android,
    required this.device,
    required this.status,
  });

  final Step? step;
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
  late int? _minute = widget.smaller ? null : widget.step?.startMinute;
  late StepReminder _reminder = widget.smaller
      ? StepReminder.off
      : (widget.step?.reminder ?? StepReminder.off);
  late DeviceStatus _status = widget.status;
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
    if (result != null && mounted) setState(() => _day = result);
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

  void _save() {
    if (!_form.currentState!.validate()) return;
    Navigator.pop<StepDraft>(context, (
      title: _text.text.trim(),
      day: _day,
      startMinute: _minute,
      durationMinutes: int.parse(_minutes.text),
      reminder: _minute == null ? StepReminder.off : _reminder,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final time = _minute;
    final hasReminder = time != null && _reminder != StepReminder.off;
    return AlertDialog(
      title: Text(
        widget.smaller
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
              title: const Text('Date'),
              subtitle: Text(
                MaterialLocalizations.of(context).formatMediumDate(_day),
              ),
              onTap: _pickDate,
            ),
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
                  .where(
                    (choice) =>
                        widget.android ||
                        choice != StepReminder.hard ||
                        _reminder == choice,
                  )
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
            if (hasReminder) ...[
              const SizedBox(height: 8),
              Text(
                _reminder == StepReminder.hard
                    ? widget.android
                          ? 'Pings 10 minutes before and after. At 15 minutes, it rings and vibrates until you start or dismiss. Dismissing shows a 10-second message.'
                          : 'Pings 10 minutes before, at start time, and 10 minutes after. At 15 minutes, iOS 26 can ring with alarm permission. Other iPhones use a notification. Open the final alert for a 10-second prompt.'
                    : widget.android
                    ? 'Pings 10 minutes before and after. A motivational prompt follows at 15 minutes.'
                    : 'Pings 10 minutes before, at start time, and 10 minutes after. A motivational prompt follows at 15 minutes.',
                style: const TextStyle(color: muted),
              ),
              if (!_status.notifications)
                _permission(
                  _reminder == StepReminder.hard
                      ? 'Allow notifications for the pings and the alarm controls on your lock screen.'
                      : 'Allow notifications to receive the step pings.',
                  'Enable notifications',
                  'notifications',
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
          onPressed: _save,
          child: Text(widget.smaller ? 'Save smaller step' : 'Save step'),
        ),
      ],
    );
  }
}

class StepQuoteDialog extends StatefulWidget {
  const StepQuoteDialog({super.key, required this.step, required this.hard});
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
  });
  final int completed, total;
  final List<Step> due;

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
            '$completed of $total steps completed this week.',
            style: const TextStyle(color: muted),
          ),
          const SizedBox(height: 12),
          if (due.isEmpty)
            const Text('You have no unfinished steps due.')
          else ...[
            const Text('Choose a step to finish, shrink, or reschedule.'),
            const SizedBox(height: 8),
            for (final step in due)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const IconTile(Icons.arrow_forward),
                title: Text(step.title),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.pop(context, step),
              ),
          ],
        ],
      ),
    ),
  );
}
