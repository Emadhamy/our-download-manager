import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:odm_app/theme/odm_glass.dart';
import 'package:odm_app/theme/odm_theme.dart';

/// Regression guard for the glass fill (phase 9.20): the fill used to be
/// passed as `color` in the same `BoxDecoration` as the sheen `gradient`,
/// and Flutter ignores `color` when a gradient is present. The fill must
/// live on its own decoration and the sheen on another.
/// Also guards the phase 10.2 dark fix: a deep-navy translucent tint (not a
/// milky white haze) and a deeper scrim behind sheets.
void main() {
  Future<List<BoxDecoration>> pumpGlass(
    WidgetTester tester,
    Brightness brightness,
    OdmGlassLevel level,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: brightness == Brightness.dark ? OdmTheme.dark : OdmTheme.light,
        home: Scaffold(
          body: Center(
            child: OdmGlassSurface(
              level: level,
              child: const SizedBox(width: 120, height: 60, child: Text('نص')),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return tester
        .widgetList<DecoratedBox>(find.byType(DecoratedBox))
        .map((w) => w.decoration)
        .whereType<BoxDecoration>()
        .toList();
  }

  testWidgets('light glass applies its fill as a standalone colour', (tester) async {
    final decorations =
        await pumpGlass(tester, Brightness.light, OdmGlassLevel.strong);
    final fill = OdmGlass.style(OdmGlassLevel.strong, Brightness.light).fill;

    // No decoration mixes a fill colour with a gradient.
    expect(
      decorations.any((d) => d.color != null && d.gradient != null),
      isFalse,
    );
    expect(decorations.any((d) => d.color == fill), isTrue);
    expect(fill.a, greaterThan(0.9));
  });

  testWidgets('dark glass uses a deep translucent navy fill', (tester) async {
    final decorations =
        await pumpGlass(tester, Brightness.dark, OdmGlassLevel.regular);
    final fill = OdmGlass.style(OdmGlassLevel.regular, Brightness.dark).fill;

    expect(decorations.any((d) => d.color == fill), isTrue);
    expect(fill.a, inInclusiveRange(0.3, 0.7));
    expect(fill.r, lessThan(0.2)); // navy, not white haze
    expect(fill.b, greaterThan(fill.r));
  });

  test('dark scrim is deeper than the light scrim', () {
    expect(
      OdmGlass.scrimFor(Brightness.dark).a,
      greaterThan(OdmGlass.scrimFor(Brightness.light).a),
    );
  });
}
