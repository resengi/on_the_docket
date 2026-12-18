import 'package:docket/app.dart';
import 'package:docket/core/constants/app_strings.dart';
import 'package:docket/data/security/old_planners.dart';
import 'package:docket/pages/settings/privacy_security_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../support/fake_old_planners.dart';
import '../../support/test_planner.dart';

void main() {
  late List<OldPlanner> setAside;
  late TestPlanner planner;

  setUpAll(() async => setAside = await twoOldPlanners());
  setUp(() async => planner = await TestPlanner.open());

  /// Shows Privacy & Security with [oldPlanners] on the phone.
  Future<void> showPage(
    WidgetTester tester,
    FakeOldPlanners oldPlanners,
  ) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: planner.settings),
          Provider<OldPlanners>.value(value: oldPlanners),
        ],
        child: GateApp(
          home: PrivacySecurityPage(repository: planner.repository),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final row = find.text(AppStrings.oldPlanners);

  testWidgets('shows no Old Planners row without old planners', (tester) async {
    await showPage(tester, FakeOldPlanners([]));

    expect(row, findsNothing);
  });

  testWidgets('counts the old planners on the phone', (tester) async {
    await showPage(tester, FakeOldPlanners(setAside));

    expect(row, findsOneWidget);
    expect(find.text('2 planners set aside on this phone'), findsOneWidget);
  });

  testWidgets('says when the old planners could not be checked', (
    tester,
  ) async {
    await showPage(tester, FakeOldPlanners(setAside)..refuseListing = true);

    expect(row, findsOneWidget);
    expect(find.text('Couldn’t be checked just now'), findsOneWidget);
  });

  testWidgets('counts the old planners again on coming back to the page', (
    tester,
  ) async {
    final oldPlanners = FakeOldPlanners(setAside);
    await showPage(tester, oldPlanners);

    await tester.tap(row);
    await tester.pumpAndSettle();
    oldPlanners.planners.removeAt(0);
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.text('1 planner set aside on this phone'), findsOneWidget);
  });
}
