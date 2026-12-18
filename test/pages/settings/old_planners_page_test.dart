import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:docket/app.dart';
import 'package:docket/core/constants/app_strings.dart';
import 'package:docket/data/models/task_label.dart';
import 'package:docket/data/repositories/docket_repository.dart';
import 'package:docket/data/security/old_planners.dart';
import 'package:docket/data/security/recovery_key.dart';
import 'package:docket/data/services/change_set.dart';
import 'package:docket/pages/security/enter_recovery_key_page.dart';
import 'package:docket/pages/settings/old_planners_page.dart';
import 'package:docket/shared/utils/date_utils.dart';
import 'package:docket/shared/widgets/change_review_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:timezone/data/latest.dart' as tz;

import '../../support/fake_old_planners.dart';
import '../../support/home_label.dart';
import '../../support/refused_writes.dart';
import '../../support/test_planner.dart';

/// A full backup whose planner holds [labels].
String _backupWith(List<Map<String, Object>> labels) => json.encode({
  'app': 'docket',
  'version': '1.0',
  'kind': 'backup',
  'exportedAt': '2026-12-01T09:00:00.000',
  'labels': labels,
  'tasks': <Object>[],
  'events': <Object>[],
  'taskOccurrences': <Object>[],
  'eventOccurrences': <Object>[],
  'dayNotes': <Object>[],
  'trash': <Object>[],
});

/// A full backup whose planner holds one label, Home.
final _backup = _backupWith([homeLabel]);

/// A repository whose comparisons of a full backup with the planner can be
/// made to fail or to wait.
class _ControlledCheck extends DocketRepository {
  _ControlledCheck({
    required super.storageService,
    required super.notificationService,
    required super.getSettings,
  });

  /// The comparison, counted from 1, that fails, if any.
  int? failingCall;

  /// When set, every comparison waits until it completes.
  Completer<void>? go;

  var _calls = 0;

  @override
  Future<ChangeSet> validateFullImport(Map<String, dynamic> data) async {
    if (++_calls == failingCall) throw Exception('The read failed.');
    await go?.future;
    return super.validateFullImport(data);
  }
}

void main() {
  final key = RecoveryKey.generate(Random(7));

  /// Set aside on 10 December at 3:41 PM, then on 1 December at 9:30 AM.
  late List<OldPlanner> setAside;
  late TestPlanner planner;
  late _ControlledCheck repository;
  late FakeOldPlanners oldPlanners;

  setUpAll(() async {
    tz.initializeTimeZones();
    setAside = await twoOldPlanners();
  });

  setUp(() async {
    AppDateUtils.now = () => DateTime(2026, 12, 13, 9);
    planner = await TestPlanner.open(repository: _ControlledCheck.new);
    repository = planner.repository as _ControlledCheck;
    oldPlanners = FakeOldPlanners(
      setAside,
      readsAs: (key: key, backup: _backup),
    );
  });

  tearDown(() => AppDateUtils.now = DateTime.now);

  Future<void> showPage(WidgetTester tester) async {
    await tester.pumpWidget(
      GateApp(
        home: OldPlannersPage(oldPlanners: oldPlanners, repository: repository),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Shows the page over a root page, which going back returns to.
  Future<void> showPageOverRoot(WidgetTester tester) async {
    await tester.pumpWidget(
      GateApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => OldPlannersPage(
                  oldPlanners: oldPlanners,
                  repository: repository,
                ),
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  /// Taps Bring Back on the planner set aside on 10 December and submits
  /// [withKey] on the key page, which then closes once the key opens it.
  Future<void> submitKeyForLatest(
    WidgetTester tester,
    RecoveryKey withKey,
  ) async {
    await tester.tap(find.text('Bring Back').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), withKey.formatted);
    await tester.tap(find.text('Continue'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  /// Taps Bring Back on the planner set aside on 10 December and submits
  /// [withKey] on the key page.
  Future<void> bringBackLatest(WidgetTester tester, RecoveryKey withKey) async {
    await submitKeyForLatest(tester, withKey);
    await tester.pumpAndSettle();
  }

  /// Expects progress on the row of the planner the page works for, with
  /// every button off.
  void expectWorking(WidgetTester tester) {
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Bring Back'), findsOneWidget);
    expect(
      tester.widget<TextButton>(find.byType(TextButton)).onPressed,
      isNull,
    );
    for (final delete in tester.widgetList<IconButton>(
      find.byType(IconButton),
    )) {
      expect(delete.onPressed, isNull);
    }
  }

  /// Applies the change review.
  Future<void> apply(WidgetTester tester) async {
    await tester.tap(find.text(AppStrings.apply));
    await tester.pumpAndSettle();
  }

  Future<List<String>> labelNames() async {
    final export =
        json.decode(await repository.exportAsJson()) as Map<String, dynamic>;
    return [
      for (final label in export['labels'] as List<dynamic>)
        (label as Map<String, dynamic>)['name'] as String,
    ];
  }

  /// Puts the label [label], as a full backup holds it, in the planner.
  Future<void> plannerHasLabel(Map<String, Object> label) async {
    expect(await repository.saveLabel(TaskLabel.fromJson(label)), isTrue);
  }

  final removeQuestion = find.text('Remove the old planner?');
  final allIn = find.text(
    'Its tasks, events, notes, labels and Trash are all in your planner '
    'now. Removing it deletes it from this phone for good, with its '
    'settings and Analytics widgets.',
  );
  final notAllIn = find.text(
    'Removing it deletes it from this phone for good, with its settings '
    'and Analytics widgets and any of its data that differs from your '
    'planner.',
  );

  testWidgets('lists the old planners, the most recently set aside first', (
    tester,
  ) async {
    await showPage(tester);

    final latest = find.text('Set aside Dec 10, 2026');
    final earlier = find.text('Set aside Dec 1, 2026');
    expect(latest, findsOneWidget);
    expect(earlier, findsOneWidget);
    expect(find.text('at 3:41 PM'), findsOneWidget);
    expect(find.text('at 9:30 AM'), findsOneWidget);
    expect(
      tester.getTopLeft(latest).dy,
      lessThan(tester.getTopLeft(earlier).dy),
    );
  });

  testWidgets('brings an old planner back with its key, then removes it '
      'when the user asks', (tester) async {
    await showPage(tester);

    await bringBackLatest(tester, key);
    expect(find.byType(ChangeReviewPage), findsOneWidget);
    await apply(tester);
    expect(allIn, findsOneWidget);
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();

    expect(await labelNames(), ['Home']);
    expect(oldPlanners.planners, [setAside[1]]);
    expect(find.text('Old planner removed'), findsOneWidget);
    expect(find.text('Set aside Dec 10, 2026'), findsNothing);
    expect(find.text('Set aside Dec 1, 2026'), findsOneWidget);
    await letChangesSettle(tester);
  });

  testWidgets('keeps an old planner brought back when the user keeps it', (
    tester,
  ) async {
    await showPage(tester);

    await bringBackLatest(tester, key);
    await apply(tester);
    await tester.tap(find.text('Keep'));
    await tester.pumpAndSettle();

    expect(await labelNames(), ['Home']);
    expect(oldPlanners.planners, setAside);
    expect(find.text('Set aside Dec 10, 2026'), findsOneWidget);
    await letChangesSettle(tester);
  });

  testWidgets('merges into a planner that has data of its own', (tester) async {
    await plannerHasLabel({
      ...homeLabel,
      'id': '5b0c3c1e-8f0e-4b8e-9d0a-6f2d1c0b7a11',
      'name': 'Work',
    });
    await showPage(tester);

    await bringBackLatest(tester, key);
    await apply(tester);

    expect(allIn, findsOneWidget);
    expect(await labelNames(), unorderedEquals(['Home', 'Work']));
    await letChangesSettle(tester);
  });

  testWidgets('asks straight away whether to remove an old planner whose '
      'data is all in the planner already', (tester) async {
    await plannerHasLabel(homeLabel);
    await showPage(tester);

    await bringBackLatest(tester, key);

    expect(find.byType(ChangeReviewPage), findsNothing);
    expect(allIn, findsOneWidget);
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(oldPlanners.planners, [setAside[1]]);
    expect(find.text('Old planner removed'), findsOneWidget);
  });

  testWidgets('does not say all is in the planner where it keeps its own '
      'version', (tester) async {
    await plannerHasLabel({...homeLabel, 'name': 'House'});
    await showPage(tester);

    await bringBackLatest(tester, key);
    await tester.tap(find.text("Keep the device's: House"));
    await tester.pumpAndSettle();
    await apply(tester);

    expect(notAllIn, findsOneWidget);
    expect(await labelNames(), ['House']);
    await letChangesSettle(tester);
  });

  testWidgets('says all is in the planner once the old planner’s version is '
      'taken', (tester) async {
    await plannerHasLabel({...homeLabel, 'name': 'House'});
    await showPage(tester);

    await bringBackLatest(tester, key);
    await tester.tap(find.text("Take the backup's: Home"));
    await tester.pumpAndSettle();
    await apply(tester);

    expect(allIn, findsOneWidget);
    expect(await labelNames(), ['Home']);
    await letChangesSettle(tester);
  });

  testWidgets('shows what can’t be brought back, and asks nothing when '
      'nothing else differs', (tester) async {
    oldPlanners = FakeOldPlanners(
      setAside,
      readsAs: (
        key: key,
        backup: _backupWith([
          {...homeLabel, 'name': ''},
        ]),
      ),
    );
    await showPage(tester);

    await bringBackLatest(tester, key);
    expect(find.byType(ChangeReviewPage), findsOneWidget);
    expect(find.text('Problems'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, AppStrings.apply),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.text(AppStrings.cancel));
    await tester.pumpAndSettle();

    expect(removeQuestion, findsNothing);
    expect(oldPlanners.planners, setAside);
  });

  testWidgets('a bring back that fails keeps the old planner and asks '
      'nothing', (tester) async {
    await refuseTableWrites(
      planner.database,
      planner.database.taskLabels,
      TableWrite.insert,
    );
    await showPage(tester);

    await bringBackLatest(tester, key);
    await apply(tester);

    expect(
      find.textContaining('Could not save the old planner’s data: '),
      findsOneWidget,
    );
    expect(removeQuestion, findsNothing);
    expect(oldPlanners.planners, setAside);
  });

  testWidgets('says when the old planner can’t be compared with the '
      'planner, and asks nothing', (tester) async {
    repository.failingCall = 1;
    await showPage(tester);

    await bringBackLatest(tester, key);

    expect(
      find.text(
        'The old planner couldn’t be brought back just now. Try again.',
      ),
      findsOneWidget,
    );
    expect(find.byType(ChangeReviewPage), findsNothing);
    expect(removeQuestion, findsNothing);
  });

  testWidgets('does not say all is in the planner when that can’t be '
      'checked after bringing it back', (tester) async {
    repository.failingCall = 2;
    await showPage(tester);

    await bringBackLatest(tester, key);
    await apply(tester);

    expect(notAllIn, findsOneWidget);
    expect(await labelNames(), ['Home']);
    await letChangesSettle(tester);
  });

  testWidgets('shows progress on the planner being brought back, with every '
      'button off, until it ends', (tester) async {
    final go = repository.go = Completer<void>();
    await showPage(tester);

    await submitKeyForLatest(tester, key);

    expect(find.byType(EnterRecoveryKeyPage), findsNothing);
    expectWorking(tester);

    go.complete();
    await tester.pumpAndSettle();
    expect(find.byType(ChangeReviewPage), findsOneWidget);
    await apply(tester);
    await tester.tap(find.text('Keep'));
    await tester.pumpAndSettle();

    expect(find.byType(CircularProgressIndicator), findsNothing);
    for (final bringBack in tester.widgetList<TextButton>(
      find.byType(TextButton),
    )) {
      expect(bringBack.onPressed, isNotNull);
    }
    await letChangesSettle(tester);
  });

  testWidgets('leaving while the old planner is compared with the planner '
      'asks nothing', (tester) async {
    final go = repository.go = Completer<void>();
    await showPageOverRoot(tester);

    await submitKeyForLatest(tester, key);
    await tester.pageBack();
    await tester.pumpAndSettle();
    go.complete();
    await tester.pumpAndSettle();

    expect(find.byType(OldPlannersPage), findsNothing);
    expect(find.byType(ChangeReviewPage), findsNothing);
    expect(removeQuestion, findsNothing);
    expect(oldPlanners.planners, setAside);
  });

  testWidgets('leaving while an old planner whose data is all in the '
      'planner is compared with it asks nothing', (tester) async {
    final go = repository.go = Completer<void>();
    await plannerHasLabel(homeLabel);
    await showPageOverRoot(tester);

    await submitKeyForLatest(tester, key);
    await tester.pageBack();
    await tester.pumpAndSettle();
    go.complete();
    await tester.pumpAndSettle();

    expect(find.byType(OldPlannersPage), findsNothing);
    expect(removeQuestion, findsNothing);
    expect(oldPlanners.planners, setAside);
  });

  testWidgets('shows progress on the planner being removed, with every '
      'button off, until it ends', (tester) async {
    final removed = Completer<void>();
    oldPlanners.deletesWaitFor = removed.future;
    await showPage(tester);

    await bringBackLatest(tester, key);
    await apply(tester);
    await tester.tap(find.text('Remove'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expectWorking(tester);

    removed.complete();
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Old planner removed'), findsOneWidget);
    expect(oldPlanners.planners, [setAside[1]]);
    await letChangesSettle(tester);
  });

  testWidgets('backing out of the key page keeps the old planner and asks '
      'nothing', (tester) async {
    await showPage(tester);

    await tester.tap(find.text('Bring Back').first);
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.byType(ChangeReviewPage), findsNothing);
    expect(removeQuestion, findsNothing);
    expect(oldPlanners.planners, setAside);
  });

  testWidgets('backing out of the review keeps the old planner and asks '
      'nothing', (tester) async {
    await showPage(tester);

    await bringBackLatest(tester, key);
    await tester.tap(find.text(AppStrings.cancel));
    await tester.pumpAndSettle();

    expect(removeQuestion, findsNothing);
    expect(await labelNames(), isEmpty);
    expect(oldPlanners.planners, setAside);
    expect(find.text('Set aside Dec 10, 2026'), findsOneWidget);
  });

  testWidgets('explains a key that does not open the old planner', (
    tester,
  ) async {
    await showPage(tester);

    await bringBackLatest(tester, RecoveryKey.generate(Random(8)));

    expect(
      find.text(
        'This key doesn’t open this old planner, or the planner is '
        'damaged. Check the key and try again.',
      ),
      findsOneWidget,
    );
    expect(find.byType(EnterRecoveryKeyPage), findsOneWidget);
    expect(find.byType(ChangeReviewPage), findsNothing);
  });

  testWidgets('says a damaged old planner’s data cannot be brought back', (
    tester,
  ) async {
    oldPlanners.damage = OldPlannerProblem.damaged;
    await showPage(tester);

    await bringBackLatest(tester, key);

    expect(
      find.text(
        'This old planner is damaged, so its data can’t be brought back. '
        'You can delete it from the list.',
      ),
      findsOneWidget,
    );
    expect(find.byType(ChangeReviewPage), findsNothing);
  });

  testWidgets('says an old planner is gone, and lists it no more', (
    tester,
  ) async {
    await showPage(tester);
    oldPlanners.planners.remove(setAside[0]);

    await bringBackLatest(tester, key);
    expect(
      find.text('This old planner is no longer on this phone.'),
      findsOneWidget,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.text('Set aside Dec 10, 2026'), findsNothing);
    expect(find.text('Set aside Dec 1, 2026'), findsOneWidget);
  });

  testWidgets('deletes an old planner only once DELETE is typed', (
    tester,
  ) async {
    await showPage(tester);

    await tester.tap(find.byTooltip(AppStrings.delete).first);
    await tester.pumpAndSettle();
    final delete = find.widgetWithText(FilledButton, AppStrings.delete);
    await tester.tap(delete);
    await tester.pumpAndSettle();
    expect(oldPlanners.planners, setAside);

    await tester.enterText(find.byType(TextField), 'DELETE');
    await tester.pump();
    await tester.tap(delete);
    await tester.pumpAndSettle();

    expect(oldPlanners.planners, [setAside[1]]);
    expect(find.text('Old planner deleted'), findsOneWidget);
    expect(find.text('Set aside Dec 10, 2026'), findsNothing);
  });

  testWidgets('shows progress on the planner being deleted, with every '
      'button off, until it ends', (tester) async {
    final deleted = Completer<void>();
    oldPlanners.deletesWaitFor = deleted.future;
    await showPage(tester);

    await tester.tap(find.byTooltip(AppStrings.delete).first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'DELETE');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, AppStrings.delete));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expectWorking(tester);

    deleted.complete();
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Old planner deleted'), findsOneWidget);
    expect(oldPlanners.planners, [setAside[1]]);
  });

  testWidgets('says when an old planner could not be deleted', (tester) async {
    oldPlanners.refuseDeletes = true;
    await showPage(tester);

    await tester.tap(find.byTooltip(AppStrings.delete).first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'DELETE');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, AppStrings.delete));
    await tester.pumpAndSettle();

    expect(find.text('Could not delete the old planner.'), findsOneWidget);
    expect(find.text('Set aside Dec 10, 2026'), findsOneWidget);
  });

  testWidgets('says when the old planners could not be listed', (tester) async {
    oldPlanners.refuseListing = true;
    await showPage(tester);

    expect(find.text("Couldn't load the old planners"), findsOneWidget);
  });
}
