import 'dart:async';

import 'package:docket/app.dart';
import 'package:docket/app_root.dart';
import 'package:docket/pages/security/startup_status_page.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('tries again once, however often the button is tapped', (
    tester,
  ) async {
    final retrying = Completer<void>();
    var retries = 0;
    await tester.pumpWidget(
      GateApp(
        home: StartupFailedPage(
          StartupFailure.cannotOpen,
          retry: () {
            retries++;
            return retrying.future;
          },
        ),
      ),
    );

    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(retries, 1);

    retrying.complete();
    await tester.pump();
    await tester.tap(find.text('Try again'));
    expect(retries, 2);
  });

  testWidgets('offers no retry when encryption is missing', (tester) async {
    await tester.pumpWidget(
      GateApp(
        home: StartupFailedPage(
          StartupFailure.encryptionUnavailable,
          retry: () async {},
        ),
      ),
    );

    expect(find.text('On the Docket can’t start'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
  });
}
