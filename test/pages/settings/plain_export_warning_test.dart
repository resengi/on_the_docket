import 'dart:convert';

import 'package:docket/app.dart';
import 'package:docket/pages/settings/controllers/data_transfer_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../support/test_planner.dart';

void main() {
  late TestPlanner planner;

  /// The text put on the clipboard, in order.
  late List<String> copied;

  setUp(() async => planner = await TestPlanner.open());

  /// Shows a button that starts Settings' Export All Data.
  Future<void> showExport(WidgetTester tester) async {
    final controller = DataTransferController(repository: planner.repository);
    addTearDown(controller.dispose);

    copied = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add(
            (call.arguments as Map<Object?, Object?>)['text']! as String,
          );
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: planner.settings,
        child: GateApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => controller.exportData(context),
                child: const Text('Export All Data'),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Chooses [destination] in Export All Data's sheet.
  Future<void> export(WidgetTester tester, String destination) async {
    await tester.tap(find.text('Export All Data'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(destination));
    await tester.pumpAndSettle();
  }

  final warning = find.text('This copy is not encrypted');

  testWidgets('a clipboard copy warns first, until the user asks it not to', (
    tester,
  ) async {
    await showExport(tester);

    await export(tester, 'Copy as Plain Text');
    expect(warning, findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(copied, isEmpty);

    await export(tester, 'Copy as Plain Text');
    await tester.tap(find.text('Don’t show again'));
    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    expect(copied, hasLength(1));
    expect(json.decode(copied.single), containsPair('kind', 'backup'));
    expect(planner.settings.settings.clipboardExportWarningDismissed, isTrue);
    expect(find.text('Copied to clipboard'), findsOneWidget);
    // Lets the message go, so it doesn't cover the next sheet.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await export(tester, 'Copy as Plain Text');
    expect(warning, findsNothing);
    expect(copied, hasLength(2));
  });

  testWidgets('a plain file still warns once the clipboard warning is off', (
    tester,
  ) async {
    await showExport(tester);
    await export(tester, 'Copy as Plain Text');
    await tester.tap(find.text('Don’t show again'));
    await tester.tap(find.text('Copy'));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await export(tester, 'Save as Plain Text');

    expect(warning, findsOneWidget);
    expect(planner.settings.settings.plainExportWarningDismissed, isFalse);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });
}
