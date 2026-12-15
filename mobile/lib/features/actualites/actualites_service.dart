// lib/features/actualites/actualites_service.dart
//
// Actualités (API api/actualites.py) : fil, détail, J'aime, commentaires,
// publication, signalement ; nouveautés pour l'actualisation automatique.

import 'package:dio/dio.dart';

import '../../core/api/api_client.dart';

Map<String, dynamic> _m(dynamic v) =>
    v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};
List<Map<String, dynamic>> _l(dynamic v) =>
    v is List ? v.map(_m).toList() : <Map<String, dynamic>>[];
int _i(dynamic v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
bool _b(dynamic v) => v == true;

class AuteurActu {
  final int id;
  final String nom, initiales, role;
  final String? photoUrl;
  const AuteurActu(
      {required this.id,
      required this.nom,
      required this.initiales,
      this.role = '',
      this.photoUrl});
  factory AuteurActu.fromJson(Map<String, dynamic> j) => AuteurActu(
      id: _i(j['id']),
      nom: '${j['nom'] ?? ''}',
      initiales: '${j['initiales'] ?? ''}',
      role: '${j['role'] ?? ''}',
      photoUrl: j['photo_url']?.toString());
}

class FichierActu {
  final int id;
  final String nom, url;
  final int taille;
  const FichierActu(
      {required this.id,
      required this.nom,
      required this.url,
      this.taille = 0});
  factory FichierActu.fromJson(Map<String, dynamic> j) => FichierActu(
      id: _i(j['id']),
      nom: '${j['nom'] ?? ''}',
      url: '${j['url'] ?? ''}',
      taille: _i(j['taille']));
}

class Actualite {
  final int id;
  final AuteurActu auteur;
  final String texte, statut, statutLibelle, motifRefus;
  final String? categorie;
  final List<String> agences;
  final DateTime publieLe;
  final bool programmee, epinglee, jaimeActifs, commentairesActifs;
  int nbJaime, nbCommentaires;
  bool moiJaime;
  final List<FichierActu> images, documents;
  final FichierActu? video;
  final String? videoLien, videoMiniature;
  final bool estAuteur, peutSupprimer, peutModerer;

  Actualite({
    required this.id,
    required this.auteur,
    required this.texte,
    required this.statut,
    this.statutLibelle = '',
    this.motifRefus = '',
    this.categorie,
    this.agences = const [],
    required this.publieLe,
    this.programmee = false,
    this.epinglee = false,
    this.jaimeActifs = true,
    this.commentairesActifs = true,
    this.nbJaime = 0,
    this.nbCommentaires = 0,
    this.moiJaime = false,
    this.images = const [],
    this.documents = const [],
    this.video,
    this.videoLien,
    this.videoMiniature,
    this.estAuteur = false,
    this.peutSupprimer = false,
    this.peutModerer = false,
  });

  factory Actualite.fromJson(Map<String, dynamic> j) => Actualite(
        id: _i(j['id']),
        auteur: AuteurActu.fromJson(_m(j['auteur'])),
        texte: '${j['texte'] ?? ''}',
        statut: '${j['statut'] ?? ''}',
        statutLibelle: '${j['statut_libelle'] ?? ''}',
        motifRefus: '${j['motif_refus'] ?? ''}',
        categorie: _m(j['categorie'])['libelle']?.toString(),
        agences: _l(j['agences']).map((a) => '${a['nom']}').toList(),
        publieLe:
            DateTime.tryParse('${j['publie_le']}')?.toLocal() ?? DateTime.now(),
        programmee: _b(j['programmee']),
        epinglee: _b(j['epinglee']),
        jaimeActifs: _b(j['jaime_actifs']),
        commentairesActifs: _b(j['commentaires_actifs']),
        nbJaime: _i(j['nb_jaime']),
        nbCommentaires: _i(j['nb_commentaires']),
        moiJaime: _b(j['moi_jaime']),
        images: _l(j['images']).map(FichierActu.fromJson).toList(),
        documents: _l(j['documents']).map(FichierActu.fromJson).toList(),
        video: j['video'] is Map ? FichierActu.fromJson(_m(j['video'])) : null,
        videoLien: j['video_lien']?.toString(),
        videoMiniature: _m(j['video_embed'])['miniature']?.toString(),
        estAuteur: _b(j['est_auteur']),
        peutSupprimer: _b(j['peut_supprimer']),
        peutModerer: _b(j['peut_moderer']),
      );

  String get public =>
      agences.isEmpty ? 'Toutes les agences' : agences.join(', ');
}

class CommentaireActu {
  final int id;
  final int? parentId;
  final AuteurActu auteur;
  String texte;
  final bool masque;
  final DateTime date;
  int nbJaime;
  bool moiJaime;
  final bool peutSupprimer;

  CommentaireActu({
    required this.id,
    this.parentId,
    required this.auteur,
    required this.texte,
    this.masque = false,
    required this.date,
    this.nbJaime = 0,
    this.moiJaime = false,
    this.peutSupprimer = false,
  });

  factory CommentaireActu.fromJson(Map<String, dynamic> j) => CommentaireActu(
        id: _i(j['id']),
        parentId: j['parent_id'] == null ? null : _i(j['parent_id']),
        auteur: AuteurActu.fromJson(_m(j['auteur'])),
        texte: '${j['texte'] ?? ''}',
        masque: _b(j['masque']),
        date: DateTime.tryParse('${j['created_at']}')?.toLocal() ??
            DateTime.now(),
        nbJaime: _i(j['nb_jaime']),
        moiJaime: _b(j['moi_jaime']),
        peutSupprimer: _b(j['peut_supprimer']),
      );
}

class DroitsActu {
  final bool acces, publier, sansValidation, epingler, restrictionAgences;
  final bool videosHebergees, liensVideo;
  final int videoMaxMo, imageMaxMo, maxImages;
  final List<({int id, String libelle})> categories;
  final List<({int id, String nom})> agences;
  const DroitsActu({
    this.acces = false,
    this.publier = false,
    this.sansValidation = false,
    this.epingler = false,
    this.restrictionAgences = true,
    this.videosHebergees = true,
    this.liensVideo = true,
    this.videoMaxMo = 50,
    this.imageMaxMo = 10,
    this.maxImages = 10,
    this.categories = const [],
    this.agences = const [],
  });
  factory DroitsActu.fromJson(Map<String, dynamic> j) {
    final r = _m(j['reglages']);
    return DroitsActu(
      acces: _b(j['acces']),
      publier: _b(j['publier']),
      sansValidation: _b(j['sans_validation']),
      epingler: _b(j['epingler']),
      restrictionAgences: _b(r['restriction_agences']),
      videosHebergees: _b(r['videos_hebergees']),
      liensVideo: _b(r['liens_video']),
      videoMaxMo: _i(r['video_max_mo']),
      imageMaxMo: _i(r['image_max_mo']),
      maxImages: _i(r['max_images']),
      categories: _l(j['categories'])
          .map((c) => (id: _i(c['id']), libelle: '${c['libelle']}'))
          .toList(),
      agences: _l(j['agences'])
          .map((a) => (id: _i(a['id']), nom: '${a['nom']}'))
          .toList(),
    );
  }
}

class PageActus {
  final List<Actualite> actus;
  final int page, nbPages;
  final String maintenant;
  const PageActus(this.actus, this.page, this.nbPages, this.maintenant);
}

class ActualitesService {
  Future<DroitsActu> droits() async => DroitsActu.fromJson(
      _m((await apiClient.get('/actualites/droits/')).data));

  Future<PageActus> fil({int? categorie, int page = 1}) async {
    final d = _m((await apiClient.get('/actualites/', params: {
      if (categorie != null) 'categorie': categorie,
      'page': page,
      'page_size': 10,
    }))
        .data);
    return PageActus(_l(d['resultats']).map(Actualite.fromJson).toList(),
        _i(d['page']), _i(d['nb_pages']), '${d['maintenant'] ?? ''}');
  }

  Future<({Actualite actu, List<CommentaireActu> commentaires})> detail(
      int id) async {
    final d = _m((await apiClient.get('/actualites/$id/')).data);
    return (
      actu: Actualite.fromJson(d),
      commentaires: _l(d['commentaires']).map(CommentaireActu.fromJson).toList()
    );
  }

  Future<({bool moiJaime, int nb})> jaime(int id) async {
    final d = _m((await apiClient.post('/actualites/$id/jaime/')).data);
    return (moiJaime: _b(d['moi_jaime']), nb: _i(d['nb_jaime']));
  }

  Future<({bool moiJaime, int nb})> jaimeCommentaire(int id) async {
    final d =
        _m((await apiClient.post('/actualites/commentaires/$id/jaime/')).data);
    return (moiJaime: _b(d['moi_jaime']), nb: _i(d['nb_jaime']));
  }

  /// Nouveaux / modifiés depuis « depuis » ; ids : commentaires encore visibles
  Future<
      ({
        String maintenant,
        List<CommentaireActu> commentaires,
        List<int>? ids,
        int nbCommentaires,
        int nbJaime
      })> commentaires(int id, {String? depuis}) async {
    final d = _m((await apiClient.get('/actualites/$id/commentaires/',
            params: {if (depuis != null) 'depuis': depuis}))
        .data);
    return (
      maintenant: '${d['maintenant'] ?? ''}',
      commentaires:
          _l(d['commentaires']).map(CommentaireActu.fromJson).toList(),
      ids: d['ids'] is List ? (d['ids'] as List).map(_i).toList() : null,
      nbCommentaires: _i(d['nb_commentaires']),
      nbJaime: _i(d['nb_jaime']),
    );
  }

  Future<CommentaireActu> commenter(int id, String texte,
          {int? parent}) async =>
      CommentaireActu.fromJson(_m((await apiClient.post(
              '/actualites/$id/commentaires/',
              data: {'texte': texte, 'parent': parent}))
          .data));

  Future<void> supprimerCommentaire(int id) =>
      apiClient.delete('/actualites/commentaires/$id/');

  Future<String> signaler(int id, String motif, {int? commentaire}) async {
    final r = await apiClient.post(
        commentaire != null
            ? '/actualites/commentaires/$commentaire/signaler/'
            : '/actualites/$id/signaler/',
        data: {'motif': motif});
    return '${_m(r.data)['detail'] ?? 'Signalé.'}';
  }

  Future<void> supprimer(int id) => apiClient.delete('/actualites/$id/');

  /// Nouvelles publications et compteurs à jour (actualisation automatique)
  Future<({String maintenant, int nouvelles, List<Map<String, dynamic>> maj})>
      nouveautes(String depuis, List<int> ids) async {
    final d = _m((await apiClient.get('/actualites/nouveautes/',
            params: {'depuis': depuis, 'ids': ids.join(',')}))
        .data);
    return (
      maintenant: '${d['maintenant'] ?? ''}',
      nouvelles: _i(d['nouvelles']),
      maj: _l(d['maj'])
    );
  }

  Future<Actualite> publier({
    required String texte,
    int? categorie,
    List<int> agences = const [],
    String videoLien = '',
    List<String> images = const [],
    String? video,
    bool jaime = true,
    bool commentaires = true,
    bool epingler = false,
    bool notifier = true,
  }) async {
    final form = FormData.fromMap({
      'texte': texte,
      'categorie': categorie?.toString() ?? '',
      'video_lien': videoLien,
      'jaime_actifs': '$jaime',
      'commentaires_actifs': '$commentaires',
      'epinglee': '$epingler',
      'notifier': '$notifier',
    });
    if (agences.isEmpty) {
      form.fields.add(const MapEntry('agences', ''));
    } else {
      for (final a in agences) {
        form.fields.add(MapEntry('agences', '$a'));
      }
    }
    for (final p in [...images, if (video != null) video]) {
      form.files.add(MapEntry('fichiers',
          await MultipartFile.fromFile(p, filename: p.split('/').last)));
    }
    return Actualite.fromJson(
        _m((await apiClient.post('/actualites/', data: form)).data));
  }
}
