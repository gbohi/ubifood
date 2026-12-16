import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:cantine_app/features/actualites/actualites_service.dart';
import 'package:cantine_app/features/actualites/lecteur_video.dart';

/// Moteur vidéo factice : enregistre les ouvertures et les commandes.
class _FauxMoteur extends VideoPlayerPlatform {
  final ouvertures = <DataSource>[];
  final commandes = <String>[];
  int echecsRestants = 0;
  final _flux = <int, StreamController<VideoEvent>>{};
  int _id = 0;

  @override
  Future<void> init() async {}

  @override
  Future<int?> create(DataSource source) async {
    ouvertures.add(source);
    final id = ++_id;
    final f = _flux[id] = StreamController<VideoEvent>();
    if (echecsRestants > 0) {
      echecsRestants--;
      f.addError(PlatformException(code: 'source', message: 'refusé'));
    } else {
      f.add(VideoEvent(
          eventType: VideoEventType.initialized,
          duration: const Duration(seconds: 95),
          size: const Size(1280, 720)));
    }
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int id) => _flux[id]!.stream;
  @override
  Future<void> dispose(int id) async => commandes.add('dispose');
  @override
  Future<void> play(int id) async => commandes.add('play');
  @override
  Future<void> pause(int id) async => commandes.add('pause');
  @override
  Future<void> setLooping(int id, bool looping) async {}
  @override
  Future<void> setVolume(int id, double volume) async {}
  @override
  Future<void> setPlaybackSpeed(int id, double speed) async {}
  @override
  Future<void> seekTo(int id, Duration position) async {}
  @override
  Future<Duration> getPosition(int id) async => Duration.zero;
  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}
  @override
  Widget buildView(int id) => const ColoredBox(color: Colors.blueGrey);
}

class _FauxService extends ActualitesService {
  int rechargements = 0;
  @override
  Future<({Actualite actu, List<CommentaireActu> commentaires})> detail(
      int id) async {
    rechargements++;
    return (
      actu: Actualite(
        id: id,
        auteur: const AuteurActu(id: 1, nom: 'Service RH', initiales: 'SR'),
        texte: 'Vidéo',
        statut: 'publiee',
        publieLe: DateTime(2026, 12, 16),
        video: const FichierActu(
            id: 7, nom: 'cuisine.mp4', url: 'http://serveur/f/7/?s=nouveau'),
      ),
      commentaires: <CommentaireActu>[]
    );
  }
}

const _video =
    FichierActu(id: 7, nom: 'cuisine.mp4', url: 'http://serveur/f/7/?s=ancien');

Widget _ecran(Widget enfant) => MaterialApp(
    home: Scaffold(
        body: SingleChildScrollView(
            child: Padding(padding: const EdgeInsets.all(16), child: enfant))));

void main() {
  late _FauxMoteur moteur;
  setUp(() => VideoPlayerPlatform.instance = moteur = _FauxMoteur());

  testWidgets('la vidéo est lue dans l\'application, avec le compte connecté',
      (tester) async {
    await tester.pumpWidget(_ecran(LecteurVideo(
        actualiteId: 3, video: _video, jeton: () async => 'JETON')));
    await tester.pumpAndSettle();

    // Le lecteur s'identifie avec le compte connecté (le lien signé n'est qu'un secours)
    expect(moteur.ouvertures.single.uri, 'http://serveur/f/7/?s=ancien');
    expect(moteur.ouvertures.single.httpHeaders,
        {'Authorization': 'Bearer JETON'});
    // Prête : bouton lecture et durée affichés, plus de cadre noir vide
    expect(find.byKey(const Key('video-lecture')), findsOneWidget);
    expect(find.text('00:00 / 01:35'), findsOneWidget);

    await tester.tap(find.byKey(const Key('lecteur-video')));
    await tester.pump();
    expect(moteur.commandes, contains('play'));
    expect(find.byKey(const Key('video-lecture')), findsNothing);

    await tester.tap(find.byKey(const Key('lecteur-video')));
    await tester.pump();
    expect(moteur.commandes, contains('pause'));

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    expect(moteur.commandes, contains('dispose'));
  });

  testWidgets(
      'échec : « Réessayer » recharge la publication et relance la lecture',
      (tester) async {
    moteur.echecsRestants = 1;
    final service = _FauxService();
    await tester.pumpWidget(_ecran(LecteurVideo(
        actualiteId: 3,
        video: _video,
        service: service,
        jeton: () async => null)));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Vidéo indisponible pour le moment'), findsOneWidget);

    await tester.tap(find.byKey(const Key('video-reessayer')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(service.rechargements, 1);
    expect(moteur.ouvertures.last.uri, 'http://serveur/f/7/?s=nouveau');
    expect(moteur.ouvertures.last.httpHeaders, isEmpty);
    expect(find.byKey(const Key('video-lecture')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
