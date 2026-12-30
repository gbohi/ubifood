// Compte importé : mot de passe provisoire à remplacer avant d'accéder à
// l'application — modèle, écran imposé (sans retour, avec « Se déconnecter »),
// sans débordement sur 320 px, en clair et en sombre.

import 'package:cantine_app/features/profil/change_password_screen.dart';
import 'package:cantine_app/shared/models/models.dart';
import 'package:cantine_app/shared/providers/app_provider.dart';
import 'package:cantine_app/shared/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

AuthUser _user({bool provisoire = true}) => AuthUser.fromJson({
      'id': 5,
      'username': '02001',
      'nom': 'KOUASSI',
      'prenom': 'Awa',
      'roles': ['employe'],
      'doit_changer_mdp': provisoire,
    });

void main() {
  test('doit_changer_mdp lu depuis le profil (absent : faux)', () {
    expect(_user().doitChangerMdp, isTrue);
    expect(_user(provisoire: false).doitChangerMdp, isFalse);
    expect(AuthUser.fromJson({'id': 1}).doitChangerMdp, isFalse);
  });

  for (final sombre in [false, true]) {
    testWidgets('Écran imposé (${sombre ? 'sombre' : 'clair'})',
        (tester) async {
      tester.view.physicalSize = const Size(320, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final auth = AuthProvider()..utilisateurPourTest = _user();
      await tester.pumpWidget(ChangeNotifierProvider<AuthProvider>.value(
        value: auth,
        child: MaterialApp(
          theme: sombre ? AppTheme.dark() : AppTheme.light(),
          home: const ChangePasswordScreen(provisoire: true),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Choisissez votre mot de passe'), findsOneWidget);
      expect(find.text('Bienvenue Awa !'), findsOneWidget);
      expect(find.text('Mot de passe provisoire'), findsOneWidget);
      expect(find.byTooltip('Retour'), findsNothing);
      expect(find.byIcon(Icons.arrow_back_rounded), findsNothing);
      expect(find.text('Se déconnecter'), findsOneWidget);
      expect(find.text('Enregistrer et continuer'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Écran normal du profil inchangé', (tester) async {
    final auth = AuthProvider()..utilisateurPourTest = _user(provisoire: false);
    await tester.pumpWidget(ChangeNotifierProvider<AuthProvider>.value(
      value: auth,
      child: MaterialApp(
          theme: AppTheme.light(), home: const ChangePasswordScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Modifier le mot de passe'), findsWidgets);
    expect(find.text('Mot de passe actuel'), findsOneWidget);
    expect(find.text('Se déconnecter'), findsNothing);
  });
}
