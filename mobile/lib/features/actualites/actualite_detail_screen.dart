// lib/features/actualites/actualite_detail_screen.dart
//
// Une publication et ses commentaires (réponses, J'aime, supprimer, signaler).
// Les nouveaux commentaires s'affichent tout seuls (actualisation toutes les 8 s).
// Ouvert depuis le fil ou en touchant une notification « actualité ».

import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/api/api_client.dart';
import '../../shared/theme/app_theme.dart';
import 'actualites_screen.dart';
import 'actualites_service.dart';

class ActualiteDetailScreen extends StatefulWidget {
  final int id;
  final ActualitesService? service;
  final Duration actualisation;
  const ActualiteDetailScreen(
      {super.key,
      required this.id,
      this.service,
      this.actualisation = const Duration(seconds: 8)});

  @override
  State<ActualiteDetailScreen> createState() => _ActualiteDetailScreenState();
}

class _ActualiteDetailScreenState extends State<ActualiteDetailScreen> {
  late final ActualitesService _api = widget.service ?? ActualitesService();
  final _saisie = TextEditingController();
  Actualite? _a;
  List<CommentaireActu> _commentaires = [];
  CommentaireActu? _reponseA;
  String _depuis = '';
  String? _erreur;
  bool _envoi = false;
  Timer? _minuterie;

  @override
  void initState() {
    super.initState();
    _charger();
    _minuterie = Timer.periodic(widget.actualisation, (_) => _actualiser());
  }

  @override
  void dispose() {
    _minuterie?.cancel();
    _saisie.dispose();
    super.dispose();
  }

  Future<void> _charger() async {
    try {
      final d = await _api.detail(widget.id);
      final c = await _api.commentaires(widget.id);
      if (!mounted) return;
      setState(() {
        _a = d.actu;
        _commentaires = c.commentaires;
        _depuis = c.maintenant;
        _erreur = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _erreur =
            messageErreurApi(e) ?? "Cette publication n'est plus disponible.");
      }
    }
  }

  /// Nouveaux commentaires (et supprimés) depuis la dernière lecture
  Future<void> _actualiser() async {
    if (!mounted || _depuis.isEmpty || _a == null) return;
    try {
      final r = await _api.commentaires(widget.id, depuis: _depuis);
      if (!mounted) return;
      setState(() {
        _depuis = r.maintenant;
        for (final c in r.commentaires) {
          final i = _commentaires.indexWhere((x) => x.id == c.id);
          if (i >= 0) {
            _commentaires[i] = c;
          } else {
            _commentaires.add(c);
          }
        }
        if (r.ids != null) {
          final presents = r.ids!.toSet();
          _commentaires
              .removeWhere((c) => !presents.contains(c.id) && !c.masque);
        }
        _a!.nbCommentaires = r.nbCommentaires;
        _a!.nbJaime = r.nbJaime;
      });
    } catch (_) {}
  }

  Future<void> _aimer() async {
    final a = _a;
    if (a == null || !a.jaimeActifs) return;
    try {
      final r = await _api.jaime(a.id);
      if (mounted) {
        setState(() {
          a.moiJaime = r.moiJaime;
          a.nbJaime = r.nb;
        });
      }
    } catch (e) {
      _message(messageErreurApi(e) ?? "J'aime impossible.");
    }
  }

  Future<void> _envoyer() async {
    final t = _saisie.text.trim();
    if (t.isEmpty || _envoi || _a == null) return;
    setState(() => _envoi = true);
    try {
      final c = await _api.commenter(_a!.id, t, parent: _reponseA?.id);
      if (!mounted) return;
      setState(() {
        if (!_commentaires.any((x) => x.id == c.id)) _commentaires.add(c);
        _a!.nbCommentaires++;
        _saisie.clear();
        _reponseA = null;
        _envoi = false;
      });
    } catch (e) {
      if (mounted) setState(() => _envoi = false);
      _message(messageErreurApi(e) ?? 'Commentaire non envoyé.');
    }
  }

  Future<void> _actionsCommentaire(CommentaireActu c) async {
    final choix = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (_a?.commentairesActifs ?? false)
            ListTile(
                leading: const Icon(Icons.reply_rounded),
                title: const Text('Répondre'),
                onTap: () => Navigator.pop(ctx, 'repondre')),
          if (c.peutSupprimer)
            ListTile(
                leading: const Icon(Icons.delete_outline_rounded,
                    color: AppColors.error),
                title: const Text('Supprimer'),
                onTap: () => Navigator.pop(ctx, 'supprimer'))
          else
            ListTile(
                leading: const Icon(Icons.flag_outlined),
                title: const Text('Signaler'),
                onTap: () => Navigator.pop(ctx, 'signaler')),
        ]),
      ),
    );
    if (!mounted || choix == null) return;
    if (choix == 'repondre') {
      setState(() => _reponseA = c.parentId == null
          ? c
          : _commentaires.firstWhere((x) => x.id == c.parentId,
              orElse: () => c));
    } else if (choix == 'supprimer') {
      try {
        await _api.supprimerCommentaire(c.id);
        if (!mounted) return;
        setState(() {
          final avant = _commentaires.length;
          _commentaires.removeWhere((x) => x.id == c.id || x.parentId == c.id);
          _a!.nbCommentaires -= avant - _commentaires.length;
        });
      } catch (e) {
        _message(messageErreurApi(e) ?? 'Suppression impossible.');
      }
    } else if (choix == 'signaler') {
      await _signaler(commentaire: c.id);
    }
  }

  Future<void> _signaler({int? commentaire}) async {
    final ctrl = TextEditingController();
    final motif = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Signaler'),
        content: TextField(
            controller: ctrl,
            decoration: const InputDecoration(hintText: 'Motif (facultatif)')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuler')),
          ElevatedButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text),
              child: const Text('Signaler')),
        ],
      ),
    );
    if (motif == null || _a == null) return;
    try {
      _message(await _api.signaler(_a!.id, motif, commentaire: commentaire));
    } catch (e) {
      _message(messageErreurApi(e) ?? 'Signalement impossible.');
    }
  }

  void _message(String m) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
    }
  }

  Widget _commentaire(CommentaireActu c, {bool reponse = false}) {
    final gris = Theme.of(context).brightness == Brightness.dark
        ? AppColors.darkTextSecondary
        : AppColors.lightTextSecondary;
    return Padding(
      padding: EdgeInsets.only(left: reponse ? 40 : 0, bottom: 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AvatarActu(c.auteur, taille: 30),
        const SizedBox(width: 8),
        Expanded(
          child: GestureDetector(
            onLongPress: () => _actionsCommentaire(c),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                    color: Theme.of(context).brightness == Brightness.dark
                        ? AppColors.darkSurface
                        : const Color(0xFFF1F4F8),
                    borderRadius: BorderRadius.circular(12)),
                child: Text.rich(TextSpan(children: [
                  TextSpan(
                      text: '${c.auteur.nom}  ',
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 13)),
                  TextSpan(
                      text: c.masque ? '(masqué)' : c.texte,
                      style: TextStyle(
                          fontSize: 13.5,
                          fontStyle: c.masque ? FontStyle.italic : null)),
                ])),
              ),
              Row(children: [
                Text(ilYA(c.date), style: TextStyle(fontSize: 11, color: gris)),
                if (_a?.jaimeActifs ?? false)
                  TextButton(
                    style: TextButton.styleFrom(
                        minimumSize: Size.zero,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4)),
                    onPressed: () async {
                      try {
                        final r = await _api.jaimeCommentaire(c.id);
                        if (mounted) {
                          setState(() {
                            c.moiJaime = r.moiJaime;
                            c.nbJaime = r.nb;
                          });
                        }
                      } catch (_) {}
                    },
                    child: Text(
                        "J'aime${c.nbJaime > 0 ? ' · ${c.nbJaime}' : ''}",
                        style: TextStyle(
                            fontSize: 11.5,
                            color:
                                c.moiJaime ? const Color(0xFF2F80ED) : gris)),
                  ),
                TextButton(
                  style: TextButton.styleFrom(
                      minimumSize: Size.zero,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4)),
                  onPressed: () => _actionsCommentaire(c),
                  child: Text('Plus',
                      style: TextStyle(fontSize: 11.5, color: gris)),
                ),
              ]),
            ]),
          ),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final a = _a;
    final racines = _commentaires.where((c) => c.parentId == null).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Publication'),
        actions: [
          if (a != null && !a.estAuteur)
            IconButton(
                tooltip: 'Signaler',
                onPressed: () => _signaler(),
                icon: const Icon(Icons.flag_outlined)),
        ],
      ),
      body: _erreur != null
          ? Center(
              child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(_erreur!, textAlign: TextAlign.center)))
          : a == null
              ? const Center(child: CircularProgressIndicator())
              : Column(children: [
                  Expanded(
                    child: RefreshIndicator(
                      onRefresh: _charger,
                      child: ListView(
                        padding: const EdgeInsets.all(12),
                        children: [
                          CarteActualite(
                              actu: a,
                              onAimer: _aimer,
                              onOuvrir: () {},
                              complet: true),
                          for (final c in racines) ...[
                            _commentaire(c),
                            for (final r in _commentaires
                                .where((x) => x.parentId == c.id))
                              _commentaire(r, reponse: true),
                          ],
                          if (a.commentairesActifs)
                            const Padding(
                              padding: EdgeInsets.only(top: 4),
                              child: Text(
                                  '↻ Les nouveaux commentaires s\'affichent automatiquement.',
                                  style: TextStyle(
                                      fontSize: 11.5, color: Colors.grey)),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (a.commentairesActifs && a.statut == 'publiee')
                    SafeArea(
                      top: false,
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
                        decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.surface,
                            border: const Border(
                                top: BorderSide(color: AppColors.lightBorder))),
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                          if (_reponseA != null)
                            Row(children: [
                              Expanded(
                                  child: Text(
                                      'Réponse à ${_reponseA!.auteur.nom}',
                                      style: const TextStyle(fontSize: 12))),
                              IconButton(
                                  iconSize: 18,
                                  onPressed: () =>
                                      setState(() => _reponseA = null),
                                  icon: const Icon(Icons.close_rounded)),
                            ]),
                          Row(children: [
                            Expanded(
                              child: TextField(
                                key: const Key('saisie-commentaire'),
                                controller: _saisie,
                                maxLength: 2000,
                                minLines: 1,
                                maxLines: 4,
                                textInputAction: TextInputAction.send,
                                onSubmitted: (_) => _envoyer(),
                                decoration: const InputDecoration(
                                    hintText: 'Écrire un commentaire…',
                                    counterText: '',
                                    isDense: true,
                                    border: OutlineInputBorder(
                                        borderRadius: BorderRadius.all(
                                            Radius.circular(20)))),
                              ),
                            ),
                            IconButton(
                              key: const Key('envoyer-commentaire'),
                              onPressed: _envoi ? null : _envoyer,
                              icon: const Icon(Icons.send_rounded,
                                  color: AppColors.accentDark),
                            ),
                          ]),
                        ]),
                      ),
                    ),
                ]),
    );
  }
}
