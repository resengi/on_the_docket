import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:docket/data/security/recovery_key.dart';
import 'package:docket/pages/security/enter_recovery_key_page.dart';
import 'package:docket/shared/services/backup_files.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final key = RecoveryKey.generate(Random(4));

  /// Shows the page, handing every key the user submits to [onSubmit].
  Future<void> showPage(
    WidgetTester tester,
    Future<String?> Function(RecoveryKey key) onSubmit,
  ) => tester.pumpWidget(
    MaterialApp(
      home: EnterRecoveryKeyPage(
        title: 'Enter your recovery key',
        explanation: 'Type the key.',
        onSubmit: onSubmit,
      ),
    ),
  );

  Future<void> submit(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.tap(find.text('Continue'));
    await tester.pump();
  }

  bool fieldEnabled(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).enabled ?? true;

  testWidgets('a key with a typo is explained and never submitted', (
    tester,
  ) async {
    var submitted = false;
    await showPage(tester, (_) async {
      submitted = true;
      return null;
    });
    final formatted = key.formatted;
    final typo = formatted.replaceRange(0, 1, formatted[0] == 'A' ? 'B' : 'A');

    await submit(tester, typo);

    expect(find.textContaining('isn’t right'), findsOneWidget);
    expect(submitted, isFalse);
  });

  testWidgets('takes input again with the message a key gets back', (
    tester,
  ) async {
    final answer = Completer<String?>();
    RecoveryKey? submitted;
    await showPage(tester, (k) {
      submitted = k;
      return answer.future;
    });

    await submit(tester, key.formatted.toLowerCase().replaceAll('-', ''));
    expect(submitted, key);
    expect(fieldEnabled(tester), isFalse);

    answer.complete('This key doesn’t open your planner.');
    await tester.pump();
    expect(find.text('This key doesn’t open your planner.'), findsOneWidget);
    expect(fieldEnabled(tester), isTrue);
  });

  testWidgets('stays while a key is being tried', (tester) async {
    final answer = Completer<String?>();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => EnterRecoveryKeyPage(
                  title: 'Enter your recovery key',
                  explanation: 'Type the key.',
                  onSubmit: (_) => answer.future,
                ),
              ),
            ),
            child: const Text('Unlock'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));

    await submit(tester, key.formatted);
    await navigator.maybePop();
    // The spinner turns while the key is tried, so the page never settles.
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(EnterRecoveryKeyPage), findsOneWidget);

    answer.complete('Try another key.');
    await tester.pump();
    await navigator.maybePop();
    await tester.pumpAndSettle();
    expect(find.byType(EnterRecoveryKeyPage), findsNothing);
  });

  group('askForBackupKey', () {
    /// Opens the prompt from a page, with [open] trying each key, and
    /// returns what the prompt returned once it closes.
    Future<Future<T?>> ask<T extends Object>(
      WidgetTester tester,
      Future<T> Function(RecoveryKey key) open,
    ) async {
      late Future<T?> result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => result = askForBackupKey(
                context,
                explanation: 'The backup’s key.',
                open: open,
              ),
              child: const Text('Restore'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Restore'));
      await tester.pumpAndSettle();
      return result;
    }

    testWidgets('returns what the key opened', (tester) async {
      final result = await ask(tester, (k) async => 'opened with $k');

      await submit(tester, key.formatted);
      await tester.pumpAndSettle();

      expect(await result, 'opened with $key');
      expect(find.byType(EnterRecoveryKeyPage), findsNothing);
    });

    testWidgets('shows why a key does not open the backup', (tester) async {
      await ask<String>(
        tester,
        (_) async => throw const BackupFileException('Not this key.'),
      );

      await submit(tester, key.formatted);
      await tester.pump();

      expect(find.text('Not this key.'), findsOneWidget);
      expect(fieldEnabled(tester), isTrue);
    });

    testWidgets('says the backup could not be opened for any other '
        'failure', (tester) async {
      await ask<String>(
        tester,
        (_) async => throw const FileSystemException('unreadable'),
      );

      await submit(tester, key.formatted);
      await tester.pump();

      expect(find.textContaining('couldn’t be opened'), findsOneWidget);
      expect(fieldEnabled(tester), isTrue);
    });
  });
}
