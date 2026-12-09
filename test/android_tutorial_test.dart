import 'package:focous/main.dart';
import 'package:focous/plan.dart';
import 'package:focous/views.dart';
import 'package:flutter/material.dart' hide Step;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'Android tutorial practices real actions and can resume after relaunch',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(380, 740));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const channel = MethodChannel('com.focous/device');
      const older = Step(
        id: 'older',
        title: 'Older unfinished step',
        day: '2025-01-01',
      );
      var saved = const Plan(steps: [older]).encode();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'load':
            return saved;
          case 'save':
            saved = call.arguments as String;
            return null;
          case 'status':
            return <String, Object>{};
          case 'apps':
            return [
              <String, Object>{'package': 'test.video', 'name': 'Video'},
            ];
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      Future<void> openApp() async {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildTheme(),
            home: const FocousHome(android: true),
          ),
        );
        await tester.pumpAndSettle();
      }

      Future<void> tapText(String label) async {
        final control = find.text(label);
        await tester.ensureVisible(control);
        await tester.tap(control);
        await tester.pumpAndSettle();
      }

      await openApp();
      await tapText('Continue');
      await tapText('Continue');
      await tapText('Choose a direction');
      await tapText('Continue');
      await tapText('Continue without app limits');
      await tapText('Continue');
      await tapText('Start tutorial');

      expect(find.text('Tutorial · 1 of 3'), findsOneWidget);
      expect(find.text('Add step').hitTestable(), findsOneWidget);
      await tapText('Add step');
      await tapText('Cancel');
      expect(Plan.decode(saved).tutorial?.stage, TutorialStage.addStep);

      await tapText('Add step');
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Next step'),
        'Write the next paragraph',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Duration'),
        '17',
      );
      await tapText('Save step');
      final added = Plan.decode(saved);
      final created = added.steps.singleWhere(
        (step) => step.title == 'Write the next paragraph',
      );
      expect(added.tutorial?.stepId, created.id);

      await tester.pumpWidget(const SizedBox.shrink());
      await openApp();
      expect(find.text('Tutorial · 2 of 3'), findsOneWidget);
      expect(find.text('Start 17 minutes').hitTestable(), findsOneWidget);
      await tapText('Start 17 minutes');
      final running = Plan.decode(saved);
      expect(running.session?.stepId, created.id);
      expect(
        running.session?.remaining(DateTime.now()).inMinutes,
        inInclusiveRange(16, 17),
      );
      expect(running.steps.first.started, isFalse);
      expect(find.text('Tutorial · 3 of 3'), findsOneWidget);

      await tapText('Focus');
      expect(find.text('Add app').hitTestable(), findsOneWidget);
      await tapText('Add app');
      await tapText('Video');
      await tapText('Save limit');
      expect(find.text('Tutorial complete'), findsOneWidget);
      await tapText('Done');
      var complete = Plan.decode(saved);
      expect(complete.tutorial, isNull);
      expect(complete.limits.single.minutes, 30);
      expect(complete.steps.map((step) => step.id), [older.id, created.id]);

      await tapText('Settings');
      await tapText('Interactive tutorial');
      expect(find.text('Tutorial · 1 of 3'), findsOneWidget);
      await tapText('Skip tutorial');
      complete = Plan.decode(saved);
      expect(complete.tutorial, isNull);
      expect(complete.limits.single.package, 'test.video');
      expect(complete.session?.stepId, created.id);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
