import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:minserve_editor/src/code_editor.dart';

void main() {
  /// La hauteur des numéros de ligne et celle du texte : égales si aucun numéro
  /// ne passe à la ligne.
  Future<(double, double)> heights(
    WidgetTester tester,
    int lines,
    double textScale,
  ) async {
    final c = TextEditingController(text: List.filled(lines, 'x').join('\n'));
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: Scaffold(
            body: SizedBox(
              width: 600,
              height: 400,
              child: CodeEditor(controller: c),
            ),
          ),
        ),
      ),
    );
    final numbers = find.byWidgetPredicate(
      (w) => w is Text && (w.data ?? '').startsWith('1\n2\n'),
    );
    return (
      tester.getSize(numbers).height,
      tester.getSize(find.byKey(const Key('code'))).height,
    );
  }

  for (final scale in [1.0, 1.3, 1.5, 2.0]) {
    for (final lines in [99, 999, 1000, 1200, 10000]) {
      testWidgets('numéros de ligne : $lines lignes, texte à $scale', (
        tester,
      ) async {
        final (numbers, text) = await heights(tester, lines, scale);
        // Aucun numéro ne passe à la ligne : autant de hauteur que le texte.
        expect(numbers, closeTo(text, 0.5));
      });
    }
  }
}
