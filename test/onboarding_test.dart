import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focous/main.dart';
import 'package:focous/plan.dart';

void main() {
  test('legacy saved plans and fresh installs pick the right entry screen', () {
    expect(Plan.decode(null).onboardingComplete, isFalse);
    expect(Plan.decode('{"goal":"Write a script"}').onboardingComplete, isTrue);
    expect(Plan.decode(const Plan().encode()).onboardingComplete, isFalse);
  });

  testWidgets(
    'onboarding uses the answers, saves the first step, and stays complete',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(440, 940));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const channel = MethodChannel('com.focous/device');
      String? saved;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'load':
            return saved;
          case 'save':
            saved = call.arguments as String;
          case 'status':
            return <String, Object>{};
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      Future<void> tapText(String label) async {
        final control = find.text(label);
        await tester.ensureVisible(control);
        await tester.tap(control);
        await tester.pumpAndSettle();
      }

      await tester.pumpWidget(const FocousApp());
      await tester.pumpAndSettle();
      await tapText('My screen time crowds out things I care about.');
      await tapText('I want to feel like I’m making progress again.');
      await tapText('Continue');
      await tapText('I plan the work, then put off the first move.');
      await tapText('Continue');
      expect(find.text('You want some of your time back.'), findsOneWidget);
      expect(
        find.text('You want to see something moving forward.'),
        findsOneWidget,
      );
      expect(find.text('The first move is getting delayed.'), findsOneWidget);
      await tapText('Choose a direction');
      await tapText('Work and build something');
      await tapText('Continue');
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'Publish my first video');
      await tester.enterText(fields.at(1), 'Write the opening lines');
      await tapText('Continue');
      expect(find.text('Here’s how FOCOUS works.'), findsOneWidget);
      await tapText('Open FOCOUS');
      final plan = Plan.decode(saved);
      expect(plan.onboardingComplete, isTrue);
      expect(plan.goal, 'Publish my first video');
      expect(plan.motivationPrompt, contains('opening your notes'));
      expect(
        saved,
        isNot(contains('I plan the work, then put off the first move.')),
      );
      expect(plan.steps.single.title, 'Write the opening lines');
      expect(find.text('Next step'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(const FocousApp());
      await tester.pumpAndSettle();
      expect(find.text('Publish my first video'), findsOneWidget);
      expect(find.text('What brought you here?'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
