import 'package:flutter/material.dart' hide Step;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focous/main.dart';
import 'package:focous/plan.dart';

void main() {
  testWidgets('a target and step can be saved and marked complete', (
    tester,
  ) async {
    const channel = MethodChannel('com.focous/device');
    String? saved = const Plan(onboardingComplete: true).encode();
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

    await tester.pumpWidget(const FocousApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Set a target'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).first,
      'Publish my first video',
    );
    await tester.tap(find.text('Save target'));
    await tester.pumpAndSettle();
    expect(Plan.decode(saved).goal, 'Publish my first video');

    await tester.ensureVisible(find.text('Add step'));
    await tester.tap(find.text('Add step'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Next step'),
      'Write three opening lines',
    );
    await tester.enterText(find.widgetWithText(TextFormField, 'Duration'), '1');
    await tester.tap(find.text('Save step'));
    await tester.pumpAndSettle();
    expect(find.text('Start 1 minute'), findsOneWidget);

    await tester.tap(find.text('Week'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(Checkbox));
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();

    expect(Plan.decode(saved).steps.single.done, isTrue);
    expect(find.text('1 of 1 step done'), findsOneWidget);
    await tester.tap(find.byTooltip('Step options'));
    await tester.pumpAndSettle();
    expect(find.text('Mark incomplete'), findsOneWidget);
    expect(find.text('Make it smaller'), findsNothing);
    expect(find.text('Move to another day'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
