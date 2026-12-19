import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Xcode project objects have distinct identifiers', () {
    // Check the source directly. A plist decoder can silently replace an
    // earlier entry when a build configuration reuses a file reference ID.
    final source = File(
      'ios/Runner.xcodeproj/project.pbxproj',
    ).readAsStringSync();
    final declarations = RegExp(
      r'^\s*([0-9A-Fa-f]{24})\s*(?:/\*[^\n]*?\*/\s*)?=\s*\{\s*isa\s*=\s*(\w+)',
      multiLine: true,
    );
    final objects = <String, String>{};
    for (final match in declarations.allMatches(source)) {
      final id = match[1]!;
      final kind = match[2]!;
      expect(
        objects.containsKey(id),
        isFalse,
        reason: '$id is used for both ${objects[id]} and $kind',
      );
      objects[id] = kind;
    }
    expect(
      objects.values,
      containsAll([
        'PBXProject',
        'PBXNativeTarget',
        'XCBuildConfiguration',
        'PBXFileReference',
      ]),
    );
    for (final match in RegExp(
      r'\bfileRef = ([0-9A-Fa-f]{24})\b',
    ).allMatches(source)) {
      expect(
        objects[match[1]],
        anyOf(
          'PBXFileReference',
          'PBXVariantGroup',
          'PBXReferenceProxy',
          'XCVersionGroup',
        ),
        reason: 'Invalid file reference ${match[1]}',
      );
    }
  });
}
