// lib/features/profil/change_password_screen.dart

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/providers/app_provider.dart';
import '../../core/api/api_client.dart';
import '../../core/widgets/common_widgets.dart';
import '../auth/password_rules.dart';

class ChangePasswordScreen extends StatefulWidget {
  /// Compte importé : mot de passe provisoire à remplacer avant d'accéder à
  /// l'application (pas de retour possible, seulement « Se déconnecter »).
  final bool provisoire;
  const ChangePasswordScreen({super.key, this.provisoire = false});
  @override
  State<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends State<ChangePasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  final _ancienCtrl = TextEditingController();
  final _nouveauCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();

  bool _showAncien = false;
  bool _showNouveau = false;
  bool _showConfirm = false;
  bool _loading = false;
  String? _erreur;
  bool _succes = false;

  // ── Critères de force du mot de passe ─────────────────────
  bool get _has8Chars => _nouveauCtrl.text.length >= 8;
  bool get _hasMajuscule => _nouveauCtrl.text.contains(RegExp(r'[A-Z]'));
  bool get _hasChiffre => _nouveauCtrl.text.contains(RegExp(r'[0-9]'));
  bool get _hasSpecial => _nouveauCtrl.text.contains(regexCaractereSpecial);
  bool get _motDePasseValide =>
      _has8Chars && _hasMajuscule && _hasChiffre && _hasSpecial;

  @override
  void dispose() {
    _ancienCtrl.dispose();
    _nouveauCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final provisoire = widget.provisoire;
    final prenom = context.watch<AuthProvider>().user?.prenom ?? '';
    return Scaffold(
      body: Column(children: [
        EnTeteMarine(
          titre: provisoire
              ? 'Choisissez votre mot de passe'
              : 'Modifier le mot de passe',
          sousTitre: '8 car. · majuscule · chiffre · spécial',
          retour: provisoire ? false : null,
        ),
        Expanded(
            child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Form(
            key: _formKey,
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              // ── Bannière succès ───────────────────────────────
              if (_succes && !provisoire)
                _SuccesBanner(onDismiss: () => Navigator.pop(context)),

              // ── Illustration + titre ──────────────────────────
              Center(
                  child: Container(
                width: 80,
                height: 80,
                margin: const EdgeInsets.only(bottom: 20),
                decoration: BoxDecoration(
                  color: (isDark ? AppColors.accent : AppColors.primary)
                      .withOpacity(isDark ? 0.12 : 0.08),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Icon(Icons.lock_outline_rounded,
                    color: isDark ? AppColors.accent : AppColors.primary,
                    size: 38),
              )),

              Text(
                  provisoire
                      ? 'Bienvenue${prenom.isNotEmpty ? ' $prenom' : ''} !'
                      : 'Nouveau mot de passe',
                  style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: 4),
              Text(
                  provisoire
                      ? 'Votre compte a été créé avec un mot de passe provisoire. '
                          'Remplacez-le par un mot de passe connu de vous seul pour continuer.'
                      : 'Choisissez un mot de passe sécurisé',
                  style: Theme.of(context).textTheme.bodyMedium),
              const SizedBox(height: 28),

              // ── Ancien mot de passe ───────────────────────────
              _SectionLabel(provisoire
                  ? 'Mot de passe provisoire'
                  : 'Mot de passe actuel'),
              const SizedBox(height: 8),
              TextFormField(
                key: const Key('mdp_ancien'),
                controller: _ancienCtrl,
                obscureText: !_showAncien,
                decoration: InputDecoration(
                  hintText: provisoire
                      ? 'Le mot de passe reçu'
                      : 'Votre mot de passe actuel',
                  prefixIcon: const Icon(Icons.lock_rounded,
                      color: AppColors.accent, size: 20),
                  suffixIcon: IconButton(
                    tooltip: _showAncien
                        ? 'Masquer le mot de passe'
                        : 'Afficher le mot de passe',
                    icon: Icon(
                        _showAncien
                            ? Icons.visibility_off_rounded
                            : Icons.visibility_rounded,
                        size: 20,
                        color: AppColors.lightTextSecondary),
                    onPressed: () => setState(() => _showAncien = !_showAncien),
                  ),
                ),
                validator: (v) {
                  if (v == null || v.isEmpty) return 'Requis';
                  return null;
                },
              ),

              const SizedBox(height: 20),

              // ── Nouveau mot de passe ──────────────────────────
              const _SectionLabel('Nouveau mot de passe'),
              const SizedBox(height: 8),
              TextFormField(
                controller: _nouveauCtrl,
                obscureText: !_showNouveau,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: 'Votre nouveau mot de passe',
                  prefixIcon: const Icon(Icons.lock_reset_rounded,
                      color: AppColors.accent, size: 20),
                  suffixIcon: IconButton(
                    tooltip: _showNouveau
                        ? 'Masquer le mot de passe'
                        : 'Afficher le mot de passe',
                    icon: Icon(
                        _showNouveau
                            ? Icons.visibility_off_rounded
                            : Icons.visibility_rounded,
                        size: 20,
                        color: AppColors.lightTextSecondary),
                    onPressed: () =>
                        setState(() => _showNouveau = !_showNouveau),
                  ),
                ),
                validator: (v) {
                  if (v == null || v.isEmpty) return 'Requis';
                  if (!_motDePasseValide) {
                    return 'Ne respecte pas les critères de sécurité';
                  }
                  if (v == _ancienCtrl.text) {
                    return 'Doit être différent du mot de passe actuel';
                  }
                  return null;
                },
              ),

              // ── Indicateur de force ───────────────────────────
              if (_nouveauCtrl.text.isNotEmpty) ...[
                const SizedBox(height: 12),
                _IndicateurForce(
                  has8Chars: _has8Chars,
                  hasMajuscule: _hasMajuscule,
                  hasChiffre: _hasChiffre,
                  hasSpecial: _hasSpecial,
                ),
              ],

              const SizedBox(height: 20),

              // ── Confirmation ──────────────────────────────────
              const _SectionLabel('Confirmer le nouveau mot de passe'),
              const SizedBox(height: 8),
              TextFormField(
                controller: _confirmCtrl,
                obscureText: !_showConfirm,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: 'Répétez le nouveau mot de passe',
                  prefixIcon: const Icon(Icons.check_circle_outline_rounded,
                      color: AppColors.accent, size: 20),
                  suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
                    // Indicateur de correspondance
                    if (_confirmCtrl.text.isNotEmpty)
                      Icon(
                          _confirmCtrl.text == _nouveauCtrl.text
                              ? Icons.check_circle_rounded
                              : Icons.cancel_rounded,
                          size: 20,
                          color: _confirmCtrl.text == _nouveauCtrl.text
                              ? AppColors.success
                              : AppColors.error),
                    IconButton(
                      tooltip: _showConfirm
                          ? 'Masquer le mot de passe'
                          : 'Afficher le mot de passe',
                      icon: Icon(
                          _showConfirm
                              ? Icons.visibility_off_rounded
                              : Icons.visibility_rounded,
                          size: 20,
                          color: AppColors.lightTextSecondary),
                      onPressed: () =>
                          setState(() => _showConfirm = !_showConfirm),
                    ),
                  ]),
                ),
                validator: (v) {
                  if (v == null || v.isEmpty) return 'Requis';
                  if (v != _nouveauCtrl.text) {
                    return 'Les mots de passe ne correspondent pas';
                  }
                  return null;
                },
              ),

              // ── Erreur API ────────────────────────────────────
              if (_erreur != null) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.errorLight,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.error.withOpacity(0.3)),
                  ),
                  child: Row(children: [
                    const Icon(Icons.error_outline_rounded,
                        color: AppColors.error, size: 18),
                    const SizedBox(width: 10),
                    Expanded(
                        child: Text(_erreur!,
                            style: const TextStyle(
                                color: AppColors.error, fontSize: 13))),
                  ]),
                ),
              ],

              const SizedBox(height: 32),

              // ── Bouton sauvegarder (vert, comme « Se connecter ») ──
              BoutonVert(
                label: _loading
                    ? 'Modification...'
                    : provisoire
                        ? 'Enregistrer et continuer'
                        : 'Modifier le mot de passe',
                icone: Icons.save_rounded,
                hauteur: 54,
                chargement: _loading,
                onPressed: _loading ? null : _soumettre,
              ),

              if (provisoire) ...[
                const SizedBox(height: 12),
                Center(
                  child: TextButton.icon(
                    onPressed: _loading
                        ? null
                        : () => context.read<AuthProvider>().logout(),
                    icon: const Icon(Icons.logout_rounded, size: 18),
                    label: const Text('Se déconnecter'),
                  ),
                ),
              ],

              const SizedBox(height: 40),
            ]),
          ),
        )),
      ]),
    );
  }

  Future<void> _soumettre() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _loading = true;
      _erreur = null;
    });

    try {
      // Récupérer l'ID de l'user connecté
      final auth = context.read<AuthProvider>();
      final userId = auth.user?.id;
      if (userId == null) throw Exception('Utilisateur non connecté');

      // Vérifier d'abord l'ancien mot de passe via le token JWT
      // en tentant une connexion
      // ✅ Appel de l'endpoint existant dans Django
      await apiClient.patch(
        '/users/$userId/changer-mot-de-passe/',
        data: {
          'old_password': _ancienCtrl.text,
          'password': _nouveauCtrl.text,
        },
      );

      if (!mounted) return;
      if (widget.provisoire) {
        // Profil rechargé : l'application s'ouvre (AuthGate)
        await context.read<AuthProvider>().mdpProvisoireRemplace();
        return;
      }
      setState(() {
        _loading = false;
        _succes = true;
      });

      // Vider les champs
      _ancienCtrl.clear();
      _nouveauCtrl.clear();
      _confirmCtrl.clear();

      // Snackbar succès
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: const Row(children: [
          Icon(Icons.check_circle_rounded, color: Colors.white),
          SizedBox(width: 8),
          Text('Mot de passe modifié avec succès !'),
        ]),
        backgroundColor: AppColors.success,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        margin: const EdgeInsets.all(12),
      ));

      // Retour après 1.5s
      await Future.delayed(const Duration(milliseconds: 1500));
      if (mounted) Navigator.pop(context);
    } catch (e) {
      // Message exact du serveur (« Mot de passe actuel incorrect. »,
      // règle de complexité non respectée…). Avant, toute erreur 400
      // affichait « Mot de passe actuel incorrect ».
      if (!mounted) return;
      setState(() {
        _loading = false;
        _erreur =
            messageErreurApi(e) ?? 'Erreur lors de la modification. Réessayez.';
      });
    }
  }
}

// ══════════════════════════════════════════════════════════════
// INDICATEUR DE FORCE DU MOT DE PASSE
// ══════════════════════════════════════════════════════════════

class _IndicateurForce extends StatelessWidget {
  final bool has8Chars;
  final bool hasMajuscule;
  final bool hasChiffre;
  final bool hasSpecial;

  const _IndicateurForce({
    required this.has8Chars,
    required this.hasMajuscule,
    required this.hasChiffre,
    required this.hasSpecial,
  });

  int get _score =>
      (has8Chars ? 1 : 0) +
      (hasMajuscule ? 1 : 0) +
      (hasChiffre ? 1 : 0) +
      (hasSpecial ? 1 : 0);

  Color get _couleurForce {
    if (_score <= 1) return AppColors.error;
    if (_score == 2) return AppColors.warning;
    if (_score == 3) return const Color(0xFF90EE90);
    return AppColors.success;
  }

  String get _labelForce {
    if (_score <= 1) return 'Faible';
    if (_score == 2) return 'Moyen';
    if (_score == 3) return 'Fort';
    return 'Très fort';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkCard : AppColors.lightBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
            color: isDark ? AppColors.darkBorder : AppColors.lightBorder),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // Barre de force
        Row(children: [
          Expanded(
              child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: _score / 4,
              backgroundColor:
                  isDark ? AppColors.darkBorder : AppColors.lightBorder,
              valueColor: AlwaysStoppedAnimation<Color>(_couleurForce),
              minHeight: 6,
            ),
          )),
          const SizedBox(width: 10),
          Text(_labelForce,
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: _couleurForce)),
        ]),

        const SizedBox(height: 12),

        // Critères
        Wrap(spacing: 12, runSpacing: 8, children: [
          _Critere('8 car. min', has8Chars),
          _Critere('1 majuscule', hasMajuscule),
          _Critere('1 chiffre', hasChiffre),
          _Critere('1 caractère spécial', hasSpecial),
        ]),
      ]),
    );
  }
}

class _Critere extends StatelessWidget {
  final String label;
  final bool valide;
  const _Critere(this.label, this.valide);

  @override
  Widget build(BuildContext context) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(
        valide
            ? Icons.check_circle_rounded
            : Icons.radio_button_unchecked_rounded,
        size: 14,
        color: valide ? AppColors.success : AppColors.lightTextSecondary,
      ),
      const SizedBox(width: 4),
      Text(label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: valide ? FontWeight.w600 : FontWeight.w400,
            color: valide ? AppColors.success : AppColors.lightTextSecondary,
          )),
    ]);
  }
}

// ── Bannière succès ────────────────────────────────────────────

class _SuccesBanner extends StatelessWidget {
  final VoidCallback onDismiss;
  const _SuccesBanner({required this.onDismiss});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 20),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.successLight,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.success.withOpacity(0.4)),
      ),
      child: Row(children: [
        const Icon(Icons.check_circle_rounded,
            color: AppColors.success, size: 22),
        const SizedBox(width: 10),
        const Expanded(
            child: Text('Mot de passe modifié avec succès !',
                style: TextStyle(
                    color: AppColors.success,
                    fontWeight: FontWeight.w600,
                    fontSize: 13))),
        GestureDetector(
            onTap: onDismiss,
            child: const Icon(Icons.close_rounded,
                color: AppColors.success, size: 18)),
      ]),
    );
  }
}

// ── Label de section ───────────────────────────────────────────

class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) => Text(text,
      style: Theme.of(context)
          .textTheme
          .labelLarge
          ?.copyWith(color: AppColors.lightTextSecondary));
}
