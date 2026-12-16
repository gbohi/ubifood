// lib/features/actualites/lecteur_video.dart
//
// Lecteur vidéo intégré des actualités (vidéos hébergées sur le serveur UbiFood).
// La première image sert d'aperçu ; lecture / pause au toucher, barre de
// progression, plein écran. Le lecteur s'identifie avec le compte connecté
// (en-tête Authorization) : le lien signé n'est qu'un secours.
// Les liens YouTube / Vimeo restent ouverts dans l'application correspondante.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../../core/api/api_client.dart';
import 'actualites_service.dart';

/// Fabrique du contrôleur : remplaçable dans les tests.
typedef FabriqueControleur = VideoPlayerController Function(
    Uri url, Map<String, String> entetes);

VideoPlayerController _controleurReseau(Uri url, Map<String, String> entetes) =>
    VideoPlayerController.networkUrl(url, httpHeaders: entetes);

class LecteurVideo extends StatefulWidget {
  final int actualiteId;
  final FichierActu video;
  final ActualitesService? service;
  final FabriqueControleur fabrique;
  final Future<String?> Function()? jeton;

  const LecteurVideo({
    super.key,
    required this.actualiteId,
    required this.video,
    this.service,
    this.fabrique = _controleurReseau,
    this.jeton,
  });

  @override
  State<LecteurVideo> createState() => _LecteurVideoState();
}

class _LecteurVideoState extends State<LecteurVideo>
    with WidgetsBindingObserver {
  VideoPlayerController? _c;
  bool _erreur = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ouvrir(widget.video.url);
  }

  Future<void> _ouvrir(String url) async {
    String? jeton;
    try {
      jeton = await (widget.jeton ?? apiClient.getAccessToken)();
    } catch (_) {
      jeton = null; // stockage indisponible : le lien signé suffit
    }
    if (!mounted) return;
    final c = widget.fabrique(
        Uri.parse(url), {if (jeton != null) 'Authorization': 'Bearer $jeton'});
    setState(() {
      _c = c;
      _erreur = false;
    });
    try {
      await c.initialize();
      if (!mounted) return;
      c.addListener(_maj);
      setState(() {});
    } catch (_) {
      if (mounted) setState(() => _erreur = true);
    }
  }

  /// Échec (jeton expiré, réseau…) : la publication est rechargée — le jeton
  /// est renouvelé et le lien signé aussi — puis le lecteur relancé.
  Future<void> _reessayer() async {
    final ancien = _c;
    setState(() {
      _c = null;
      _erreur = false;
    });
    ancien?.removeListener(_maj);
    unawaited(ancien?.dispose());
    var url = widget.video.url;
    try {
      final d = await (widget.service ?? ActualitesService())
          .detail(widget.actualiteId);
      url = d.actu.video?.url ?? url;
    } catch (_) {}
    if (mounted) await _ouvrir(url);
  }

  void _maj() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState etat) {
    if (etat != AppLifecycleState.resumed) _c?.pause();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _c?.removeListener(_maj);
    _c?.dispose();
    super.dispose();
  }

  void _basculer() {
    final c = _c;
    if (c == null || !c.value.isInitialized) return;
    if (c.value.isPlaying) {
      c.pause();
    } else {
      if (c.value.position >= c.value.duration) c.seekTo(Duration.zero);
      c.play();
    }
  }

  Future<void> _pleinEcran() async {
    final c = _c;
    if (c == null) return;
    await Navigator.of(context).push(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => _PleinEcran(controleur: c),
    ));
    await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    final pret = c != null && c.value.isInitialized;
    final ratio =
        pret && c.value.aspectRatio > 0 ? c.value.aspectRatio : 16 / 9;
    return ClipRRect(
      key: const Key('lecteur-video'),
      borderRadius: BorderRadius.circular(12),
      child: ColoredBox(
        color: Colors.black,
        child: AspectRatio(
          // Vidéo verticale (téléphone) : cadre limité au format carré dans le fil
          aspectRatio: ratio < 1 ? 1 : ratio,
          child: _erreur
              ? _Erreur(onReessayer: _reessayer)
              : !pret
                  ? const Center(
                      child: SizedBox(
                          width: 28,
                          height: 28,
                          child: CircularProgressIndicator(
                              strokeWidth: 2.5, color: Colors.white70)))
                  : _Commandes(
                      controleur: c,
                      onBasculer: _basculer,
                      onPleinEcran: _pleinEcran,
                    ),
        ),
      ),
    );
  }
}

/// Image de la vidéo + commandes (lecture / pause, progression, durée, plein écran).
class _Commandes extends StatelessWidget {
  final VideoPlayerController controleur;
  final VoidCallback onBasculer;
  final VoidCallback? onPleinEcran;
  final bool pleinEcran;

  const _Commandes({
    required this.controleur,
    required this.onBasculer,
    this.onPleinEcran,
    this.pleinEcran = false,
  });

  static String _duree(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return d.inHours > 0 ? '${d.inHours}:$m:$s' : '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final v = controleur.value;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onBasculer,
      child: Stack(fit: StackFit.expand, children: [
        Center(
          child: AspectRatio(
            aspectRatio: v.aspectRatio > 0 ? v.aspectRatio : 16 / 9,
            child: VideoPlayer(controleur),
          ),
        ),
        if (!v.isPlaying)
          Center(
            child: Container(
              key: const Key('video-lecture'),
              decoration: const BoxDecoration(
                  color: Colors.black38, shape: BoxShape.circle),
              padding: const EdgeInsets.all(6),
              child: const Icon(Icons.play_arrow_rounded,
                  size: 52, color: Colors.white),
            ),
          ),
        if (v.isBuffering)
          const Center(
              child: CircularProgressIndicator(
                  strokeWidth: 2.5, color: Colors.white70)),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Container(
            padding: const EdgeInsets.fromLTRB(10, 14, 4, 2),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.transparent, Colors.black54],
              ),
            ),
            child: Row(children: [
              Text('${_duree(v.position)} / ${_duree(v.duration)}',
                  style: const TextStyle(color: Colors.white, fontSize: 11.5)),
              const SizedBox(width: 8),
              Expanded(
                child: VideoProgressIndicator(
                  controleur,
                  allowScrubbing: true,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  colors: const VideoProgressColors(
                      playedColor: Colors.white,
                      bufferedColor: Colors.white38,
                      backgroundColor: Colors.white24),
                ),
              ),
              IconButton(
                key: const Key('video-plein-ecran'),
                tooltip: pleinEcran ? 'Quitter le plein écran' : 'Plein écran',
                visualDensity: VisualDensity.compact,
                onPressed: pleinEcran
                    ? () => Navigator.of(context).maybePop()
                    : onPleinEcran,
                icon: Icon(
                    pleinEcran
                        ? Icons.fullscreen_exit_rounded
                        : Icons.fullscreen_rounded,
                    color: Colors.white),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _PleinEcran extends StatefulWidget {
  final VideoPlayerController controleur;
  const _PleinEcran({required this.controleur});

  @override
  State<_PleinEcran> createState() => _PleinEcranState();
}

class _PleinEcranState extends State<_PleinEcran> {
  @override
  void initState() {
    super.initState();
    widget.controleur.addListener(_maj);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    // Vidéo horizontale : l'écran passe en paysage
    if (widget.controleur.value.aspectRatio > 1) {
      SystemChrome.setPreferredOrientations(
          [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    }
  }

  void _maj() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.controleur.removeListener(_maj);
    super.dispose();
  }

  void _basculer() {
    final c = widget.controleur;
    if (c.value.isPlaying) {
      c.pause();
    } else {
      if (c.value.position >= c.value.duration) c.seekTo(Duration.zero);
      c.play();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: _Commandes(
              controleur: widget.controleur,
              onBasculer: _basculer,
              pleinEcran: true),
        ),
      );
}

class _Erreur extends StatelessWidget {
  final VoidCallback onReessayer;
  const _Erreur({required this.onReessayer});

  @override
  Widget build(BuildContext context) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.videocam_off_outlined,
              color: Colors.white70, size: 34),
          const SizedBox(height: 6),
          const Text('Vidéo indisponible pour le moment',
              style: TextStyle(color: Colors.white, fontSize: 13)),
          TextButton.icon(
            key: const Key('video-reessayer'),
            onPressed: onReessayer,
            icon: const Icon(Icons.refresh_rounded, color: Colors.white),
            label:
                const Text('Réessayer', style: TextStyle(color: Colors.white)),
          ),
        ]),
      );
}
