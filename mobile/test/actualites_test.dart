import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cantine_app/core/services/notification_routage.dart';
import 'package:cantine_app/features/actualites/actualites_screen.dart';
import 'package:cantine_app/features/actualites/actualites_service.dart';

Actualite _actu(int id, {String texte = 'Info', bool epinglee = false}) =>
    Actualite(
      id: id,
      auteur: const AuteurActu(id: 1, nom: 'Service RH', initiales: 'SR'),
      texte: texte,
      statut: 'publiee',
      publieLe: DateTime.now().subtract(const Duration(hours: 2)),
      epinglee: epinglee,
      nbJaime: 3,
    );

class _Faux extends ActualitesService {
  int nouvelles = 0;
  int jaimes = 0;
  @override
  Future<DroitsActu> droits() async => const DroitsActu(
      acces: true,
      publier: true,
      categories: [(id: 1, libelle: 'Recrutement')]);
  @override
  Future<PageActus> fil({int? categorie, int page = 1}) async => PageActus(
      [_actu(1, texte: 'Nous **recrutons**', epinglee: true), _actu(2)],
      1,
      1,
      '2026-12-15T10:00:00Z');
  @override
  Future<({String maintenant, int nouvelles, List<Map<String, dynamic>> maj})>
      nouveautes(String depuis, List<int> ids) async => (
            maintenant: depuis,
            nouvelles: nouvelles,
            maj: [
              {'id': 2, 'nb_jaime': 9, 'nb_commentaires': 4, 'moi_jaime': false}
            ]
          );
  @override
  Future<({bool moiJaime, int nb})> jaime(int id) async {
    jaimes++;
    return (moiJaime: true, nb: 4);
  }
}

void main() {
  testWidgets('fil : publications, J\'aime et actualisation automatique',
      (tester) async {
    final faux = _Faux();
    await tester.pumpWidget(MaterialApp(
        home: ActualitesScreen(
            service: faux, actualisation: const Duration(seconds: 1))));
    await tester.pumpAndSettle();
    expect(find.text('Nous recrutons'), findsOneWidget); // « ** » retirés
    expect(find.text('📌 Épinglé'), findsOneWidget);
    expect(find.byKey(const Key('publier-actualite')), findsOneWidget);
    await tester.tap(find.byKey(const Key('jaime-1')));
    await tester.pumpAndSettle();
    expect(faux.jaimes, 1);
    // Un autre employé publie et commente : visible sans recharger
    faux.nouvelles = 2;
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('2 nouvelles publications'), findsOneWidget);
    expect(find.text('4 commentaires'), findsOneWidget);
  });

  test('notification « actualité » : la publication s\'ouvre', () {
    expect(actualiteAOuvrir({'type': 'actualite', 'actualite_id': '12'}), 12);
    expect(actualiteAOuvrir({'type': 'jeu', 'actualite_id': '12'}), isNull);
  });
}
