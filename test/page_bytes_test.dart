import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:minserve_core/minserve_core.dart';
import 'package:minserve_editor/src/preview/page_preview.dart';

import 'editor_page_test.dart' show pumpEditor, FakeFiles;

String _service(String ecran) =>
    '''
debut: a
pages:
  a:
    ecran:
$ecran
''';

void main() {
  int shown(WidgetTester tester) {
    final text = tester.widget<Text>(find.byKey(const Key('page-bytes'))).data!;
    return int.parse(text.replaceAll(RegExp(r'\D'), ''));
  }

  testWidgets('la vue Page donne le nombre d\'octets de la page', (
    tester,
  ) async {
    await pumpEditor(tester, FakeFiles());
    const short = '      - efface\n      - ecrit: "Bonjour"';
    await tester.enterText(find.byKey(const Key('code')), _service(short));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const Key('node-a')));
    await tester.pumpAndSettle();
    // Dans le graphe seul, pas encore dans la vue Page.
    expect(find.byKey(const Key('page-bytes')), findsNothing);
    await tester.tap(find.byKey(const Key('open-page')));
    await tester.pumpAndSettle();
    final service = Service.parseString(_service(short));
    final expected = pageByteCount(service, service.pages['a']!)!;
    expect(expected, greaterThan(7));
    expect(shown(tester), expected);
    expect(
      tester.widget<Text>(find.byKey(const Key('page-bytes'))).data,
      endsWith(' octets'),
    );
    // Une instruction de plus : plus d'octets.
    await tester.enterText(
      find.byKey(const Key('code')),
      _service('$short\n      - ecrit: "Et au revoir"'),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(shown(tester), greaterThan(expected));
  });
}
