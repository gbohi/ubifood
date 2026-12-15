// lib/features/actualites/publier_actualite_screen.dart
//
// Publier depuis le téléphone : texte, photos (galerie ou appareil), une
// vidéo, lien YouTube / Vimeo, catégorie, public (agences), options.
// Les documents PDF / Word / Excel se joignent depuis le site web.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/api/api_client.dart';
import '../../shared/theme/app_theme.dart';
import 'actualites_service.dart';

class PublierActualiteScreen extends StatefulWidget {
  final DroitsActu droits;
  final ActualitesService? service;
  const PublierActualiteScreen({super.key, required this.droits, this.service});

  @override
  State<PublierActualiteScreen> createState() => _PublierActualiteScreenState();
}

class _PublierActualiteScreenState extends State<PublierActualiteScreen> {
  late final ActualitesService _api = widget.service ?? ActualitesService();
  final _texte = TextEditingController();
  final _lien = TextEditingController();
  final List<XFile> _images = [];
  XFile? _video;
  int? _categorie;
  bool _toutes = true;
  final Set<int> _agences = {};
  bool _jaime = true, _commentaires = true, _epingler = false, _notifier = true;
  bool _envoi = false;
  String? _erreur;

  DroitsActu get d => widget.droits;

  @override
  void dispose() {
    _texte.dispose();
    _lien.dispose();
    super.dispose();
  }

  Future<void> _ajouterImages() async {
    final choisies =
        await ImagePicker().pickMultiImage(imageQuality: 85, maxWidth: 2000);
    if (choisies.isEmpty) return;
    final place = d.maxImages - _images.length;
    final grosses = <String>[];
    for (final f in choisies.take(place)) {
      if (await File(f.path).length() > d.imageMaxMo * 1024 * 1024) {
        grosses.add(f.name);
      } else {
        _images.add(f);
      }
    }
    setState(() => _erreur = grosses.isNotEmpty
        ? '${grosses.join(', ')} : ${d.imageMaxMo} Mo au plus par image.'
        : choisies.length > place
            ? '${d.maxImages} images au plus.'
            : null);
  }

  Future<void> _ajouterVideo() async {
    final v = await ImagePicker().pickVideo(source: ImageSource.gallery);
    if (v == null) return;
    if (await File(v.path).length() > d.videoMaxMo * 1024 * 1024) {
      setState(
          () => _erreur = 'Vidéo trop lourde : ${d.videoMaxMo} Mo au plus.');
      return;
    }
    setState(() {
      _video = v;
      _erreur = null;
    });
  }

  Future<void> _envoyer() async {
    final texte = _texte.text.trim();
    if (texte.isEmpty &&
        _images.isEmpty &&
        _video == null &&
        _lien.text.trim().isEmpty) {
      setState(() =>
          _erreur = 'Écrivez un texte ou ajoutez une photo ou une vidéo.');
      return;
    }
    if (d.restrictionAgences && !_toutes && _agences.isEmpty) {
      setState(() => _erreur = 'Choisissez au moins une agence.');
      return;
    }
    setState(() {
      _envoi = true;
      _erreur = null;
    });
    try {
      final a = await _api.publier(
        texte: texte,
        categorie: _categorie,
        agences:
            d.restrictionAgences && !_toutes ? _agences.toList() : const [],
        videoLien: _lien.text.trim(),
        images: _images.map((x) => x.path).toList(),
        video: _video?.path,
        jaime: _jaime,
        commentaires: _commentaires,
        epingler: _epingler,
        notifier: _notifier,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(a.statut == 'en_attente'
              ? 'Envoyée pour validation : elle sera visible une fois validée.'
              : 'Publication en ligne.')));
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _envoi = false;
          _erreur = messageErreurApi(e) ?? 'Publication impossible.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Nouvelle publication')),
      body: ListView(padding: const EdgeInsets.all(14), children: [
        TextField(
          key: const Key('texte-publication'),
          controller: _texte,
          maxLength: 5000,
          minLines: 4,
          maxLines: 10,
          decoration: const InputDecoration(
              hintText: 'Écrivez votre message…', border: OutlineInputBorder()),
        ),
        Wrap(spacing: 8, children: [
          OutlinedButton.icon(
              onPressed: _envoi ? null : _ajouterImages,
              icon: const Icon(Icons.photo_library_outlined),
              label: const Text('Photos')),
          if (d.videosHebergees)
            OutlinedButton.icon(
                onPressed: _envoi || _video != null ? null : _ajouterVideo,
                icon: const Icon(Icons.videocam_outlined),
                label: const Text('Vidéo')),
        ]),
        if (_images.isNotEmpty || _video != null)
          SizedBox(
            height: 84,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              for (final f in _images)
                Padding(
                  padding: const EdgeInsets.only(right: 6, top: 6),
                  child: Stack(children: [
                    ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.file(File(f.path),
                            width: 76, height: 76, fit: BoxFit.cover)),
                    Positioned(
                      right: 0,
                      top: 0,
                      child: GestureDetector(
                          onTap: () => setState(() => _images.remove(f)),
                          child: const CircleAvatar(
                              radius: 11,
                              backgroundColor: Colors.black54,
                              child: Icon(Icons.close,
                                  size: 14, color: Colors.white))),
                    ),
                  ]),
                ),
              if (_video != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Chip(
                      avatar: const Icon(Icons.videocam_rounded),
                      label:
                          Text(_video!.name, overflow: TextOverflow.ellipsis),
                      onDeleted: () => setState(() => _video = null)),
                ),
            ]),
          ),
        if (d.liensVideo) ...[
          const SizedBox(height: 10),
          TextField(
              controller: _lien,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                  labelText: 'Lien YouTube ou Vimeo (facultatif)',
                  border: OutlineInputBorder(),
                  isDense: true)),
        ],
        const SizedBox(height: 12),
        DropdownButtonFormField<int?>(
          value: _categorie,
          decoration: const InputDecoration(
              labelText: 'Catégorie',
              border: OutlineInputBorder(),
              isDense: true),
          items: [
            const DropdownMenuItem(value: null, child: Text('Sans catégorie')),
            for (final c in d.categories)
              DropdownMenuItem(value: c.id, child: Text(c.libelle)),
          ],
          onChanged: (v) => setState(() => _categorie = v),
        ),
        if (d.restrictionAgences) ...[
          const SizedBox(height: 12),
          const Text('Public', style: TextStyle(fontWeight: FontWeight.w600)),
          Wrap(spacing: 6, children: [
            ChoiceChip(
                label: const Text('Toutes les agences'),
                selected: _toutes,
                onSelected: (_) => setState(() => _toutes = true)),
            ChoiceChip(
                label: const Text('Certaines agences'),
                selected: !_toutes,
                onSelected: (_) => setState(() => _toutes = false)),
          ]),
          if (!_toutes)
            Wrap(spacing: 6, children: [
              for (final a in d.agences)
                FilterChip(
                    label: Text(a.nom),
                    selected: _agences.contains(a.id),
                    onSelected: (v) => setState(
                        () => v ? _agences.add(a.id) : _agences.remove(a.id))),
            ]),
        ],
        const SizedBox(height: 6),
        SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text("J'aime"),
            value: _jaime,
            onChanged: (v) => setState(() => _jaime = v)),
        SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Commentaires'),
            value: _commentaires,
            onChanged: (v) => setState(() => _commentaires = v)),
        if (d.epingler)
          SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Épingler en haut du fil'),
              value: _epingler,
              onChanged: (v) => setState(() => _epingler = v)),
        SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Notifier les employés'),
            value: _notifier,
            onChanged: (v) => setState(() => _notifier = v)),
        const Text('Documents PDF, Word, Excel : à joindre depuis le site web.',
            style: TextStyle(fontSize: 12, color: Colors.grey)),
        if (!d.sansValidation)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
                'Votre publication sera vérifiée avant d\'être visible.',
                style: TextStyle(fontSize: 12.5, color: Color(0xFF0F3A6E))),
          ),
        if (_erreur != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child:
                Text(_erreur!, style: const TextStyle(color: AppColors.error)),
          ),
        const SizedBox(height: 14),
        ElevatedButton.icon(
          key: const Key('envoyer-publication'),
          style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.accentDark,
              foregroundColor: Colors.white,
              minimumSize: const Size.fromHeight(48)),
          onPressed: _envoi ? null : _envoyer,
          icon: _envoi
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white))
              : const Icon(Icons.send_rounded),
          label: Text(d.sansValidation ? 'Publier' : 'Envoyer pour validation'),
        ),
      ]),
    );
  }
}
