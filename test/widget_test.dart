import 'package:flutter_test/flutter_test.dart';

import 'package:flutter/material.dart';
import 'package:kirikoubf_desktop/pages/connexion_page.dart';

void main() {
  testWidgets('La page de connexion s affiche', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: ConnexionPage()),
    );

    expect(find.text('Connexion'), findsOneWidget);
    final champs = tester
        .widgetList<TextField>(find.byType(TextField))
        .toList();
    expect(champs, hasLength(2));
    expect(champs[0].decoration?.hintText, 'Email');
    expect(champs[1].decoration?.hintText, 'Mot de passe');
    expect(find.text('Se connecter'), findsOneWidget);
  });
}
