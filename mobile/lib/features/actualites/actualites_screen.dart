// lib/features/actualites/actualites_screen.dart
//
// Onglet « Actus » : fil d'actualités (catégories, épinglées, images, vidéo,
// documents, J'aime). Actualisation automatique toutes les 20 s : compteurs
// à jour et bandeau « N nouvelles publications ». Une publication s'ouvre
// avec ses commentaires (ActualiteDetailScreen).

import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api/api_client.dart';
import '../../core/config.dart';
import '../../core/widgets/common_widgets.dart';
import '../../shared/theme/app_theme.dart';
import 'actualite_detail_screen.dart';
import 'actualites_service.dart';
import 'lecteur_video.dart';
import 'publier_actualite_screen.dart';

/// « il y a 5 min », « hier », « 12/12/2026 »
String ilYA(DateTime d) {
  final s = DateTime.now().difference(d).inSeconds;
  if (s < 0) {
    return 'le ${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';
  }
  if (s < 60) return "à l'instant";
  if (s < 3600) return 'il y a ${s ~/ 60} min';
  if (s < 86400) return 'il y a ${s ~/ 3600} h';
  if (s < 172800) return 'hier';
  if (s < 7 * 86400) return 'il y a ${s ~/ 86400} jours';
  return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

/// Texte sans « ** » (mise en forme du web)
String texteBrut(String t) => t.replaceAll('**', '');

const _couleurs = [
  Color(0xFF0F3A6E),
  Color(0xFF3EC970),
  Color(0xFFF7B84B),
  Color(0xFF2F80ED),
  Color(0xFF7B61FF),
  Color(0xFFF06548),
  Color(0xFF14B8A6),
];

class AvatarActu extends StatelessWidget {
  final AuteurActu auteur;
  final double taille;
  const AvatarActu(this.auteur, {super.key, this.taille = 40});

  @override
  Widget build(BuildContext context) {
    if (auteur.photoUrl != null && auteur.photoUrl!.isNotEmpty) {
      final url = auteur.photoUrl!.startsWith('http')
          ? auteur.photoUrl!
          : '${AppConfig.serverUrl}${auteur.photoUrl}';
      return CircleAvatar(
          radius: taille / 2, backgroundImage: CachedNetworkImageProvider(url));
    }
    return CircleAvatar(
      radius: taille / 2,
      backgroundColor: _couleurs[auteur.id.abs() % _couleurs.length],
      child: Text(auteur.initiales,
          style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
              fontSize: taille * 0.33)),
    );
  }
}

Future<void> ouvrirLien(String url) async {
  final uri = Uri.tryParse(url);
  if (uri != null) await launchUrl(uri, mode: LaunchMode.externalApplication);
}

class ActualitesScreen extends StatefulWidget {
  final ActualitesService? service;
  final Duration actualisation;
  const ActualitesScreen(
      {super.key,
      this.service,
      this.actualisation = const Duration(seconds: 20)});

  @override
  State<ActualitesScreen> createState() => _ActualitesScreenState();
}

class _ActualitesScreenState extends State<ActualitesScreen>
    with WidgetsBindingObserver {
  late final ActualitesService _api = widget.service ?? ActualitesService();
  DroitsActu? _droits;
  List<Actualite> _actus = [];
  int? _categorie;
  int _page = 1, _nbPages = 1;
  String _depuis = '';
  int _nouvelles = 0;
  bool _chargement = true;
  String? _erreur;
  Timer? _minuterie;
  bool _premierPlan = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initialiser();
    _minuterie = Timer.periodic(widget.actualisation, (_) => _actualiser());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _minuterie?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _premierPlan = state == AppLifecycleState.resumed;
    if (_premierPlan) _actualiser();
  }

  Future<void> _initialiser() async {
    try {
      final d = await _api.droits();
      if (!mounted) return;
      setState(() => _droits = d);
      await _charger();
    } catch (e) {
      if (mounted) {
        setState(() {
          _chargement = false;
          _erreur =
              messageErreurApi(e) ?? "Les actualités ne sont pas disponibles.";
        });
      }
    }
  }

  Future<void> _charger({bool plus = false}) async {
    setState(() => _chargement = true);
    try {
      final p =
          await _api.fil(categorie: _categorie, page: plus ? _page + 1 : 1);
      if (!mounted) return;
      setState(() {
        _actus = plus
            ? [
                ..._actus,
                ...p.actus.where((a) => !_actus.any((x) => x.id == a.id))
              ]
            : p.actus;
        _page = p.page;
        _nbPages = p.nbPages;
        if (!plus) {
          _depuis = p.maintenant;
          _nouvelles = 0;
        }
        _erreur = null;
        _chargement = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _chargement = false;
          _erreur = messageErreurApi(e) ?? "Le fil n'a pas pu être chargé.";
        });
      }
    }
  }

  /// Compteurs à jour et nouvelles publications, sans recharger
  Future<void> _actualiser() async {
    if (!mounted ||
        !_premierPlan ||
        _depuis.isEmpty ||
        !TickerMode.of(context)) {
      return;
    }
    try {
      final n = await _api.nouveautes(_depuis,
          _actus.where((a) => a.statut == 'publiee').map((a) => a.id).toList());
      if (!mounted) return;
      setState(() {
        _nouvelles = n.nouvelles;
        for (final m in n.maj) {
          for (final a in _actus.where((x) => x.id == m['id'])) {
            a.nbJaime = (m['nb_jaime'] as num?)?.toInt() ?? a.nbJaime;
            a.nbCommentaires =
                (m['nb_commentaires'] as num?)?.toInt() ?? a.nbCommentaires;
            a.moiJaime = m['moi_jaime'] == true;
          }
        }
      });
    } catch (_) {}
  }

  Future<void> _aimer(Actualite a) async {
    if (!a.jaimeActifs) return;
    final avant = (a.moiJaime, a.nbJaime);
    setState(() {
      a.moiJaime = !avant.$1;
      a.nbJaime = avant.$2 + (avant.$1 ? -1 : 1);
    });
    try {
      final r = await _api.jaime(a.id);
      if (mounted) {
        setState(() {
          a.moiJaime = r.moiJaime;
          a.nbJaime = r.nb;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        a.moiJaime = avant.$1;
        a.nbJaime = avant.$2;
      });
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(messageErreurApi(e) ?? "J'aime impossible.")));
    }
  }

  Future<void> _ouvrir(Actualite a) async {
    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => ActualiteDetailScreen(id: a.id, service: _api)));
    if (mounted) _actualiser();
  }

  Future<void> _publier() async {
    final d = _droits;
    if (d == null) return;
    final ok = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
            builder: (_) => PublierActualiteScreen(droits: d, service: _api)));
    if (ok == true && mounted) _charger();
  }

  @override
  Widget build(BuildContext context) {
    final d = _droits;
    Widget corps;
    if (_erreur != null && _actus.isEmpty) {
      corps = ListView(padding: const EdgeInsets.all(14), children: [
        BandeauInfo(
            icone: Icons.newspaper_rounded,
            ton: TonPastille.gris,
            texte: _erreur!,
            action: TextButton(
                onPressed: _initialiser, child: const Text('Réessayer'))),
      ]);
    } else if (_chargement && _actus.isEmpty) {
      corps = ListView(padding: const EdgeInsets.all(14), children: const [
        ShimmerCard(height: 260),
        SizedBox(height: 12),
        ShimmerCard(height: 200),
      ]);
    } else {
      corps = RefreshIndicator(
        onRefresh: () => _charger(),
        child: ListView.builder(
          key: const Key('fil-actualites'),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 90),
          itemCount: _actus.length + 1,
          itemBuilder: (_, i) {
            if (i == _actus.length) {
              if (_actus.isEmpty) {
                return const Padding(
                    padding: EdgeInsets.all(40),
                    child:
                        Center(child: Text('Aucune actualité pour le moment')));
              }
              return _page < _nbPages
                  ? TextButton(
                      onPressed:
                          _chargement ? null : () => _charger(plus: true),
                      child: const Text('Voir plus de publications'))
                  : const SizedBox(height: 10);
            }
            final a = _actus[i];
            return CarteActualite(
                actu: a, onAimer: () => _aimer(a), onOuvrir: () => _ouvrir(a));
          },
        ),
      );
    }
    return Scaffold(
      floatingActionButton: (d?.publier ?? false)
          ? FloatingActionButton.extended(
              key: const Key('publier-actualite'),
              onPressed: _publier,
              backgroundColor: AppColors.accentDark,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.edit_rounded),
              label: const Text('Publier'))
          : null,
      body: Column(children: [
        EnTeteMarine(
          titre: 'Actualités',
          sousTitre: 'Les nouvelles de l\'entreprise',
          bas: d == null || d.categories.isEmpty
              ? null
              : SizedBox(
                  height: 34,
                  child: ListView(scrollDirection: Axis.horizontal, children: [
                    for (final c in [(id: 0, libelle: 'Tout'), ...d.categories])
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(c.libelle),
                          selected: (_categorie ?? 0) == c.id,
                          onSelected: (_) {
                            setState(
                                () => _categorie = c.id == 0 ? null : c.id);
                            _charger();
                          },
                        ),
                      ),
                  ]),
                ),
        ),
        if (_nouvelles > 0)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: ActionChip(
              key: const Key('nouvelles-actualites'),
              avatar: const Icon(Icons.arrow_upward_rounded,
                  size: 16, color: Colors.white),
              backgroundColor: const Color(0xFF2F80ED),
              label: Text(
                  '$_nouvelles nouvelle${_nouvelles > 1 ? 's' : ''} publication${_nouvelles > 1 ? 's' : ''}',
                  style: const TextStyle(color: Colors.white)),
              onPressed: () => _charger(),
            ),
          ),
        Expanded(child: corps),
      ]),
    );
  }
}

/// Une publication dans le fil
class CarteActualite extends StatelessWidget {
  final Actualite actu;
  final VoidCallback onAimer, onOuvrir;
  final bool complet;
  const CarteActualite(
      {super.key,
      required this.actu,
      required this.onAimer,
      required this.onOuvrir,
      this.complet = false});

  @override
  Widget build(BuildContext context) {
    final a = actu;
    final gris = Theme.of(context).brightness == Brightness.dark
        ? AppColors.darkTextSecondary
        : AppColors.lightTextSecondary;
    final texte = texteBrut(a.texte);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
              color: a.epinglee
                  ? const Color(0xFFF7D59B)
                  : AppColors.lightBorder)),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: complet ? null : onOuvrir,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (a.epinglee)
              const Padding(
                  padding: EdgeInsets.only(bottom: 6),
                  child: Text('📌 Épinglé',
                      style: TextStyle(
                          color: Color(0xFFB26A00),
                          fontSize: 12,
                          fontWeight: FontWeight.w600))),
            if (a.statut != 'publiee' || a.programmee)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                    color: const Color(0xFFFFF7E6),
                    borderRadius: BorderRadius.circular(8)),
                child: Text(
                    a.programmee
                        ? 'Programmée'
                        : '${a.statutLibelle}${a.motifRefus.isNotEmpty ? ' · ${a.motifRefus}' : ''}',
                    style: const TextStyle(
                        fontSize: 12, color: Color(0xFF8A5600))),
              ),
            Row(children: [
              AvatarActu(a.auteur),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(a.auteur.nom,
                          style: const TextStyle(
                              fontWeight: FontWeight.w700, fontSize: 14)),
                      Text(
                          [
                            ilYA(a.publieLe),
                            if (a.categorie != null) a.categorie!,
                            a.public
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: gris, fontSize: 11.5)),
                    ]),
              ),
            ]),
            if (texte.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(texte,
                    maxLines: complet ? null : 6,
                    overflow: complet ? null : TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14, height: 1.4)),
              ),
            if (a.images.isNotEmpty) ...[
              const SizedBox(height: 8),
              _Images(a.images, complet: complet),
            ],
            if (a.video != null) ...[
              const SizedBox(height: 8),
              // Vidéo hébergée : lue dans l'application
              LecteurVideo(
                  key: ValueKey('video-${a.video!.id}'),
                  actualiteId: a.id,
                  video: a.video!),
            ] else if ((a.videoLien ?? '').isNotEmpty) ...[
              const SizedBox(height: 8),
              // Lien YouTube / Vimeo : ouvert dans l'application correspondante
              InkWell(
                onTap: () => ouvrirLien(a.videoLien!),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFF0B1B2E),
                      borderRadius: BorderRadius.circular(12),
                      image: a.videoMiniature != null
                          ? DecorationImage(
                              image:
                                  CachedNetworkImageProvider(a.videoMiniature!),
                              fit: BoxFit.cover)
                          : null,
                    ),
                    child: const Center(
                        child: Icon(Icons.play_circle_fill_rounded,
                            size: 56, color: Colors.white)),
                  ),
                ),
              ),
            ],
            for (final d in a.documents)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: InkWell(
                  onTap: () => ouvrirLien('${d.url}&telecharger=1'),
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                        border: Border.all(color: AppColors.lightBorder),
                        borderRadius: BorderRadius.circular(10)),
                    child: Row(children: [
                      Icon(
                          d.nom.toLowerCase().endsWith('.pdf')
                              ? Icons.picture_as_pdf_rounded
                              : Icons.description_rounded,
                          color: d.nom.toLowerCase().endsWith('.pdf')
                              ? const Color(0xFFD9452B)
                              : const Color(0xFF2F80ED)),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text(d.nom,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w600, fontSize: 13))),
                      const Icon(Icons.download_rounded, size: 20),
                    ]),
                  ),
                ),
              ),
            if (a.statut == 'publiee' &&
                (a.jaimeActifs || a.commentairesActifs)) ...[
              const Divider(height: 18),
              Row(children: [
                if (a.jaimeActifs)
                  TextButton.icon(
                    key: Key('jaime-${a.id}'),
                    onPressed: onAimer,
                    icon: Icon(
                        a.moiJaime
                            ? Icons.thumb_up_rounded
                            : Icons.thumb_up_outlined,
                        size: 18,
                        color: a.moiJaime ? const Color(0xFF2F80ED) : gris),
                    label: Text(a.nbJaime > 0 ? '${a.nbJaime}' : "J'aime",
                        style: TextStyle(
                            color:
                                a.moiJaime ? const Color(0xFF2F80ED) : gris)),
                  ),
                const Spacer(),
                if (a.commentairesActifs)
                  TextButton.icon(
                    onPressed: complet ? null : onOuvrir,
                    icon: Icon(Icons.chat_bubble_outline_rounded,
                        size: 18, color: gris),
                    label: Text(
                        a.nbCommentaires > 0
                            ? '${a.nbCommentaires} commentaire${a.nbCommentaires > 1 ? 's' : ''}'
                            : 'Commenter',
                        style: TextStyle(color: gris)),
                  ),
              ]),
            ],
          ]),
        ),
      ),
    );
  }
}

class _Images extends StatelessWidget {
  final List<FichierActu> images;
  final bool complet;
  const _Images(this.images, {this.complet = false});

  void _voir(BuildContext context, int i) => Navigator.push(
      context,
      MaterialPageRoute(
          builder: (_) => _Visionneuse(images: images, depart: i)));

  @override
  Widget build(BuildContext context) {
    Widget image(int i, {double? hauteur}) => GestureDetector(
          onTap: () => _voir(context, i),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: CachedNetworkImage(
                imageUrl: images[i].url,
                height: hauteur,
                width: double.infinity,
                fit: BoxFit.cover,
                placeholder: (_, __) => Container(
                    height: hauteur ?? 180, color: AppColors.lightBorder)),
          ),
        );
    if (images.length == 1) return image(0, hauteur: 220);
    final n = images.length > 4 ? 4 : images.length;
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 4,
      crossAxisSpacing: 4,
      children: [
        for (var i = 0; i < n; i++)
          Stack(fit: StackFit.expand, children: [
            image(i),
            if (i == 3 && images.length > 4)
              IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                      color: Colors.black45,
                      borderRadius: BorderRadius.circular(10)),
                  alignment: Alignment.center,
                  child: Text('+${images.length - 4}',
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.w700)),
                ),
              ),
          ]),
      ],
    );
  }
}

class _Visionneuse extends StatelessWidget {
  final List<FichierActu> images;
  final int depart;
  const _Visionneuse({required this.images, required this.depart});

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
            backgroundColor: Colors.black, foregroundColor: Colors.white),
        body: PageView.builder(
          controller: PageController(initialPage: depart),
          itemCount: images.length,
          itemBuilder: (_, i) => InteractiveViewer(
              child:
                  Center(child: CachedNetworkImage(imageUrl: images[i].url))),
        ),
      );
}
