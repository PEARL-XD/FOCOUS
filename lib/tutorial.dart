part of 'views.dart';

class TutorialBanner extends StatelessWidget {
  const TutorialBanner({
    super.key,
    required this.stage,
    required this.tab,
    this.screenTime = false,
    required this.onClose,
  });

  final TutorialStage stage;
  final int tab;
  final bool screenTime;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final (position, title, detail) = switch (stage) {
      TutorialStage.addStep => (
        '1 of 3',
        'Add a step',
        tab == 0
            ? 'Tap Add step and save one action you want to take.'
            : 'Open Today to add a step.',
      ),
      TutorialStage.startTimer => (
        '2 of 3',
        'Start its timer',
        tab == 0
            ? 'Tap the highlighted Start button to time the step you just added.'
            : 'Open Today to start the timer for the step you just added.',
      ),
      TutorialStage.appLimit => (
        '3 of 3',
        'Set an app limit',
        tab == 2
            ? screenTime
                  ? 'Open App limits, then choose and save an app using Screen Time.'
                  : 'Tap Add app, pick a distraction, and save its daily limit.'
            : 'Open Focus to give a distracting app a daily time limit.',
      ),
      TutorialStage.done => (
        '3 of 3',
        'Tutorial complete',
        'Your step and app limit are saved.',
      ),
    };
    final complete = stage == TutorialStage.done;

    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 0, 22, 10),
      child: Semantics(
        container: true,
        liveRegion: true,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: activePanel,
            border: Border.all(color: activeBorder),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      complete
                          ? Icons.check_circle_outline
                          : Icons.touch_app_outlined,
                      size: 17,
                      color: lime,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Tutorial · $position',
                        style: const TextStyle(
                          color: lime,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: onClose,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 40),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      child: Text(complete ? 'Done' : 'Skip tutorial'),
                    ),
                  ],
                ),
                Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 18,
                  ),
                ),
                const SizedBox(height: 3),
                Text(detail, style: const TextStyle(color: muted, height: 1.3)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class TutorialTarget extends StatefulWidget {
  const TutorialTarget({
    super.key,
    required this.highlighted,
    required this.child,
  });

  final bool highlighted;
  final Widget child;

  @override
  State<TutorialTarget> createState() => _TutorialTargetState();
}

class _TutorialTargetState extends State<TutorialTarget> {
  @override
  void initState() {
    super.initState();
    if (widget.highlighted) _reveal();
  }

  @override
  void didUpdateWidget(TutorialTarget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.highlighted && !oldWidget.highlighted) _reveal();
  }

  void _reveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.highlighted) {
        Scrollable.ensureVisible(
          context,
          alignment: .65,
          duration: const Duration(milliseconds: 230),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.highlighted) return widget.child;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: lime, width: 1.5),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Padding(padding: const EdgeInsets.all(3), child: widget.child),
    );
  }
}
