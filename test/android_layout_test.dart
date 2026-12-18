import 'package:flutter/material.dart' hide Step;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focous/main.dart';
import 'package:focous/plan.dart';
import 'package:focous/views.dart';

void main() {
  const apps = [
    Limit(package: 'app.a', name: 'A video app with a long name', minutes: 15),
    Limit(package: 'app.b', name: 'Chat', minutes: 30),
  ];
  final first = Step(
    id: 'first',
    title: 'Write the first paragraph of my next article',
    day: dayKey(DateTime.now()),
  );
  Future<void> phone(WidgetTester tester, Widget screen) async {
    await tester.binding.setSurfaceSize(const Size(320, 560));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        restorationScopeId: 'focous',
        theme: buildTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.3)),
          child: child!,
        ),
        home: screen,
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final dialog in <Widget>[
    const AppProtectionDialog(
      app: Limit(package: 'app.a', name: 'Video', minutes: 30),
      defaultMode: FocusMode.hard,
      existing: true,
    ),
    const FocusBlockDialog(apps: apps),
    const SharedBudgetDialog(apps: apps),
    const QuickFocusDialog(apps),
    TaskLockDialog(steps: [first], apps: apps),
    const WebsiteListDialog(['example.com']),
  ]) {
    testWidgets(
      'Small Android screen with large text - ${dialog.runtimeType}',
      (tester) async {
        await phone(tester, dialog);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('A saved shared cap can be edited after removing an app', (
    tester,
  ) async {
    Future<void> open(SharedBudget? current) async {
      await tester.pumpWidget(
        MaterialApp(
          home: SharedBudgetDialog(
            key: ValueKey(current),
            apps: [apps.first],
            current: current,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    bool canSave() =>
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Save budget'),
            )
            .onPressed !=
        null;
    await open(null);
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(canSave(), isFalse);
    await open(
      const SharedBudget(
        id: 'pair',
        name: 'Video',
        minutes: 10,
        apps: {'app.a'},
      ),
    );
    expect(canSave(), isTrue);
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(canSave(), isFalse);
  });

  testWidgets('Compact Android navigation and saved limits', (tester) async {
    const channel = MethodChannel('com.focous/device');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var saved = Plan(
      onboardingComplete: true,
      goal: 'Write every morning',
      checkIn: true,
      secondCheckIn: const CheckInSlot(DateTime.wednesday, 21, 15),
      wallpaperFrequency: 2,
      steps: [first],
      limits: apps,
    ).encode();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'load') return saved;
      if (call.method == 'save') saved = call.arguments as String;
      if (call.method == 'status') return <String, Object>{};
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await phone(tester, const FocousHome(android: true));
    for (final page in ['Week', 'Focus', 'Settings', 'Today']) {
      await tester.tap(find.text(page).last);
      await tester.pumpAndSettle();
      final scroll = tester.state<ScrollableState>(
        find
            .byWidgetPredicate(
              (widget) =>
                  widget is Scrollable &&
                  widget.axisDirection == AxisDirection.down,
            )
            .first,
      );
      for (int i = 0; i < 30 && scroll.position.extentAfter > 0; i++) {
        scroll.position.jumpTo(
          scroll.position.pixels +
              scroll.position.extentAfter.clamp(0.0, 320.0),
        );
        await tester.pumpAndSettle();
      }
      expect(scroll.position.extentAfter, 0, reason: page);
      if (page == 'Settings') {
        await tester.restartAndRestore();
        await tester.pumpAndSettle();
        expect(find.byType(SettingsView), findsOneWidget);
        expect(find.text('Setup guide'), findsOneWidget);
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Progress explains missing usage and counts only recorded days', (
    tester,
  ) async {
    Future<void> show(RecentUsage usage) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProgressSheet(plan: const Plan(), usage: Future.value(usage)),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show(const RecentUsage());
    expect(find.textContaining('No complete days recorded'), findsOneWidget);
    await show(const RecentUsage(days: 1, seconds: {'a': 61, 'b': 60}));
    expect(
      find.textContaining(
        '2 min per day across 1 recorded day in the past week',
      ),
      findsOneWidget,
    );
  });

  testWidgets('Stats separate daily visits and complete days of use', (
    tester,
  ) async {
    final now = DateTime.now();
    ProtectionDay row(int offset, int blocks, int seconds) => ProtectionDay(
      day: dayKey(calendarDay(now, offset)),
      blocks: blocks,
      budgetObserved: true,
      hitBudget: blocks > 0,
      usageSeconds: seconds,
    );
    await phone(
      tester,
      Scaffold(
        body: ProtectionStatsSheet(
          history: Future.value([
            row(0, 1, 6000),
            row(-1, 0, 120),
            row(-7, 4, 240),
            row(-8, 0, 360),
          ]),
          android: true,
          showUsage: false,
        ),
      ),
    );
    expect(find.text('1 app visit blocked'), findsOneWidget);
    expect(find.text('3 min per day · 2 recorded'), findsOneWidget);
    expect(find.text('6 min per day · 1 recorded'), findsOneWidget);
  });
}
