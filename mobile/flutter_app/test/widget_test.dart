// Smoke test for the app shell: launches OdmApp and verifies the phone
// layout renders the downloads screen without throwing. The Rust engine is
// absent in widget tests, so the screen degrades to its engine/empty state.
import 'package:flutter_test/flutter_test.dart';

import 'package:odm_app/app.dart';

void main() {
  testWidgets('app shell launches the downloads screen', (tester) async {
    await tester.pumpWidget(const OdmApp());
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.takeException(), isNull);
    expect(find.text('Our Download Manager'), findsOneWidget);
  });
}
