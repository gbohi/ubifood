// lib/features/main_shell.dart

import 'actualites/actualites_screen.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../shared/theme/app_theme.dart';
import '../shared/providers/app_provider.dart';
import '../core/widgets/common_widgets.dart';
import 'dashboard/dashboard_screen.dart';
import 'menu/menu_screen.dart';
import 'commandes/commandes_screen.dart';
import 'retrait/retrait_screen.dart';
import 'profil/profil_screen.dart';
import 'facturation/facturation_screen.dart';
import 'paiements/mes_paiements_screen.dart';
import 'allergies/allergies_screen.dart';
import 'gestion/gestion_commandes_screen.dart';
import 'notifications/notification_screen.dart';
import 'popup/popup_connexion.dart';
import 'prestataire/accueil_prestataire_screen.dart';
import 'prestataire/comptoir_screen.dart';
import 'prestataire/liste_du_jour_screen.dart';

class _NavItem {
  final IconData activeIcon;
  final IconData inactiveIcon;
  final String label;
  const _NavItem(this.activeIcon, this.inactiveIcon, this.label);
}

class MainShell extends StatefulWidget {
  const MainShell({super.key});
  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _index = 0;
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final GlobalKey<GestionCommandesScreenState> _gestionKey =
      GlobalKey<GestionCommandesScreenState>();

  @override
  void initState() {
    super.initState();
    cibleNotification.addListener(_ouvrirCibleNotification);
    // Arrivée sur l'application (connexion ou session restaurée au
    // lancement) : MainShell n'est créé qu'une fois par session, la fenêtre
    // n'apparaît donc pas à chaque retour au premier plan. Sans attendre.
    // Compte prestataire : pas de fenêtre (route réservée aux employés)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (context.read<AuthProvider>().user?.isComptePrestataire ?? false) {
        return;
      }
      afficherPopupConnexion(context);
    });
  }

  @override
  void dispose() {
    cibleNotification.removeListener(_ouvrirCibleNotification);
    super.dispose();
  }

  /// Appui sur une notification : ouverture de l'onglet concerné
  void _ouvrirCibleNotification() {
    final cible = cibleNotification.value;
    if (cible == null || !mounted) return;
    cibleNotification.value = null;
    // Espace prestataire : ni menus ni commandes employé
    if (context.read<AuthProvider>().user?.isComptePrestataire ?? false) {
      return;
    }
    final isGestionnaire = context.read<AuthProvider>().isGestionnaire;
    // Sans rôle « Employé » : ni menus ni commandes à ouvrir
    if (!(context.read<AuthProvider>().user?.peutCommander ?? true)) return;
    switch (cible) {
      case CibleNotification.menus:
        setState(() => _index = 1);
      case CibleNotification.commandes:
        if (isGestionnaire) {
          // Ses propres commandes : écran poussé (pas d'onglet dédié)
          Navigator.push(context,
              MaterialPageRoute(builder: (_) => const CommandesScreen()));
        } else {
          setState(() => _index = 2);
        }
    }
  }

  List<_NavItem> _navItems(bool isGestionnaire) => [
        const _NavItem(Icons.home_rounded, Icons.home_outlined, 'Accueil'),
        const _NavItem(Icons.restaurant_menu_rounded,
            Icons.restaurant_menu_outlined, 'Menu'),
        if (!isGestionnaire) ...[
          const _NavItem(Icons.receipt_long_rounded,
              Icons.receipt_long_outlined, 'Commandes'),
          const _NavItem(Icons.account_balance_wallet_rounded,
              Icons.account_balance_wallet_outlined, 'Factures'),
        ],
        if (isGestionnaire) ...[
          const _NavItem(Icons.admin_panel_settings_rounded,
              Icons.admin_panel_settings_outlined, 'Gestion'),
          const _NavItem(
              Icons.qr_code_scanner_rounded, Icons.qr_code_outlined, 'Retrait'),
        ],
        // Actualités : avant Profil (les numéros des autres onglets ne changent pas)
        const _NavItem(
            Icons.newspaper_rounded, Icons.newspaper_outlined, 'Actus'),
        const _NavItem(
            Icons.person_rounded, Icons.person_outline_rounded, 'Profil'),
      ];

  List<Widget> _screens(bool isGestionnaire, bool peutCommander) => [
        DashboardScreen(
            onOpenDrawer: () => _scaffoldKey.currentState?.openDrawer()),
        peutCommander ? const MenuScreen() : const SansRoleEmploye(),
        if (!isGestionnaire) ...[
          peutCommander ? const CommandesScreen() : const SansRoleEmploye(),
          peutCommander ? const FacturationScreen() : const SansRoleEmploye(),
        ],
        if (isGestionnaire) ...[
          GestionCommandesScreen(key: _gestionKey),
          const RetraitScreen(),
        ],
        const ActualitesScreen(),
        const ProfilScreen(),
      ];

  /// Espace prestataire réduit : responsable → Accueil, Comptoir, Liste du
  /// jour, Profil ; agent de comptoir → Comptoir, Liste du jour, Profil.
  /// Aucun écran employé / gestionnaire (le serveur répondrait 403).
  List<_NavItem> _navItemsPrestataire(bool responsable) => [
        if (responsable)
          const _NavItem(Icons.home_rounded, Icons.home_outlined, 'Accueil'),
        const _NavItem(Icons.qr_code_scanner_rounded,
            Icons.qr_code_scanner_outlined, 'Comptoir'),
        const _NavItem(
            Icons.checklist_rounded, Icons.checklist_outlined, 'Liste du jour'),
        const _NavItem(
            Icons.person_rounded, Icons.person_outline_rounded, 'Profil'),
      ];

  List<Widget> _screensPrestataire(bool responsable) {
    final dec = responsable ? 1 : 0;
    return [
      if (responsable) const AccueilPrestataireScreen(ongletComptoir: 1),
      ComptoirScreen(ongletListe: 1 + dec),
      const ListeDuJourScreen(),
      const ProfilScreen(),
    ];
  }

  Widget _shellPrestataire(BuildContext context, bool responsable) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final items = _navItemsPrestataire(responsable);
    final screens = _screensPrestataire(responsable);
    if (_index >= items.length) _index = 0;
    return MainShellNavigator(
      navigateTo: (i) => setState(() => _index = i),
      child: PopScope(
        canPop: _index == 0,
        onPopInvoked: (didPop) {
          if (!didPop) setState(() => _index = 0);
        },
        child: Scaffold(
          body: IndexedStack(index: _index, children: screens),
          bottomNavigationBar: _barre(isDark, items, false),
        ),
      ),
    );
  }

  Widget _barre(bool isDark, List<_NavItem> items, bool compact) => Container(
        decoration: BoxDecoration(
          color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
          border: Border(
              top: BorderSide(
                  color:
                      isDark ? AppColors.darkBorder : AppColors.lightBorder)),
          boxShadow: [
            BoxShadow(
                color: Colors.black.withOpacity(isDark ? 0.3 : 0.06),
                blurRadius: 16,
                offset: const Offset(0, -4))
          ],
        ),
        child: SafeArea(
          child: SizedBox(
            height: 56,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: List.generate(
                  items.length,
                  (i) => _NavBarItem(
                        item: items[i],
                        selected: _index == i,
                        compact: compact,
                        onTap: () => setState(() => _index = i),
                      )),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final user = auth.user;
    if (user != null && user.isComptePrestataire) {
      return _shellPrestataire(context, user.isPrestataireResponsable);
    }
    final isGestionnaire = auth.isGestionnaire;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final items = _navItems(isGestionnaire);
    final screens = _screens(isGestionnaire, user?.peutCommander ?? true);

    if (_index >= items.length) _index = 0;

    return MainShellNavigator(
      navigateTo: (i) => setState(() => _index = i),
      // Bouton retour Android : retour à l'accueil au lieu de quitter
      // l'application
      child: PopScope(
        canPop: _index == 0,
        onPopInvoked: (didPop) {
          if (didPop) return;
          // Onglet Menus : retour à la page précédente du parcours
          if (_index == 1 && (retourDansMenus?.call() ?? false)) return;
          setState(() => _index = 0);
        },
        child: Scaffold(
          key: _scaffoldKey,

          drawer: _AppDrawer(
            currentIndex: _index,
            isGestionnaire: isGestionnaire,
            onNavigate: (i) {
              setState(() => _index = i);
              Navigator.pop(context);
            },
          ),

          // Pas de barre d'application : chaque onglet affiche son en-tête
          // marine (EnTeteMarine), sans flèche de retour (onglets du bas).
          body: IndexedStack(index: _index, children: screens),

          // ── Bottom nav bar ─────────────────────────────────────
          bottomNavigationBar: _barre(isDark, items, isGestionnaire),
        ),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════
// DRAWER LATÉRAL
// ══════════════════════════════════════════════════════════════

class _AppDrawer extends StatelessWidget {
  final int currentIndex;
  final bool isGestionnaire;
  final void Function(int) onNavigate;

  const _AppDrawer({
    required this.currentIndex,
    required this.isGestionnaire,
    required this.onNavigate,
  });

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final theme = context.watch<ThemeProvider>();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final user = auth.user;

    return Drawer(
      backgroundColor: isDark ? AppColors.darkSurface : AppColors.lightSurface,
      child: Column(children: [
        // ── Header ────────────────────────────────────────────
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(20, 52, 20, 24),
          decoration: const BoxDecoration(gradient: AppColors.heroGradient),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ✅ Logo + Cloche notifications côte à côte
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // Logo
                  Expanded(
                    child: SvgPicture.asset(
                      'assets/images/logo_white.svg',
                      height: 36,
                      alignment: Alignment.centerLeft,
                    ),
                  ),
                  // ✅ Cloche notifications
                  _DrawerNotificationBell(),
                ],
              ),

              const SizedBox(height: 20),

              // Avatar
              Container(
                width: 52,
                height: 52,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                    color: AppColors.accent.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(14),
                    border:
                        Border.all(color: AppColors.accent.withOpacity(0.4))),
                child: PhotoProfil(user: user, fontSize: 22),
              ),
              const SizedBox(height: 10),
              Text(user?.fullName ?? '—',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text('@${user?.username ?? ''}',
                  style: TextStyle(
                      color: Colors.white.withOpacity(0.7), fontSize: 12)),
              const SizedBox(height: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                    color: AppColors.accent.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(20),
                    border:
                        Border.all(color: AppColors.accent.withOpacity(0.4))),
                child: Text(
                    user?.isAdmin == true
                        ? '🛡️ Administrateur'
                        : isGestionnaire
                            ? '⚡ Gestionnaire'
                            : '👤 Employé',
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        ),

        // ── Items ─────────────────────────────────────────────
        Expanded(
            child: ListView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            _DrawerItem(
                icon: Icons.home_rounded,
                label: 'Accueil',
                index: 0,
                currentIndex: currentIndex,
                onTap: () => onNavigate(0)),
            _DrawerItem(
                icon: Icons.restaurant_menu_rounded,
                label: 'Menus',
                index: 1,
                currentIndex: currentIndex,
                onTap: () => onNavigate(1)),
            _DrawerItem(
                icon: Icons.receipt_long_rounded,
                label: 'Mes commandes',
                index: isGestionnaire ? -1 : 2,
                currentIndex: currentIndex,
                onTap: () {
                  if (isGestionnaire) {
                    Navigator.pop(context);
                    Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => const CommandesScreen()));
                  } else {
                    onNavigate(2);
                  }
                }),
            _DrawerItem(
                icon: Icons.account_balance_wallet_rounded,
                label: 'Ma facturation',
                index: isGestionnaire ? -1 : 3,
                currentIndex: currentIndex,
                onTap: () {
                  if (isGestionnaire) {
                    Navigator.pop(context);
                    Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => const FacturationScreen()));
                  } else {
                    onNavigate(3);
                  }
                }),
            // Compte repas : solde, paiements, mouvements, reçus (push)
            _DrawerItem(
                icon: Icons.payments_rounded,
                label: 'Mes paiements',
                index: -1,
                currentIndex: currentIndex,
                onTap: () {
                  Navigator.pop(context);
                  MesPaiementsScreen.ouvrir(context);
                }),
            if (isGestionnaire) ...[
              _DrawerItem(
                  icon: Icons.admin_panel_settings_rounded,
                  label: 'Gestion commandes',
                  index: 2,
                  currentIndex: currentIndex,
                  onTap: () => onNavigate(2)),
              _DrawerItem(
                  icon: Icons.qr_code_scanner_rounded,
                  label: 'Retrait commande',
                  index: 3,
                  currentIndex: currentIndex,
                  onTap: () => onNavigate(3)),
            ],
            _DrawerItem(
                icon: Icons.person_rounded,
                label: 'Mon profil',
                index: 4,
                currentIndex: currentIndex,
                onTap: () => onNavigate(4)),

            // Allergies (push)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
              child: ListTile(
                leading: const Icon(Icons.warning_amber_rounded,
                    color: AppColors.error, size: 20),
                title: Text('Mes allergies',
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w400,
                        color: isDark
                            ? AppColors.darkTextSecondary
                            : AppColors.lightTextSecondary)),
                dense: true,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => const AllergiesScreen()));
                },
              ),
            ),

            const SizedBox(height: 8),
            Divider(
                color: isDark ? AppColors.darkBorder : AppColors.lightBorder),
            const SizedBox(height: 8),

            // Dark mode toggle
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Container(
                decoration: BoxDecoration(
                    color:
                        isDark ? AppColors.darkCard : AppColors.lightBackground,
                    borderRadius: BorderRadius.circular(12)),
                child: SwitchListTile(
                  secondary: Icon(
                      isDark
                          ? Icons.light_mode_rounded
                          : Icons.dark_mode_rounded,
                      color: isDark ? Colors.amber : AppColors.primary,
                      size: 20),
                  title: Text(isDark ? 'Mode clair' : 'Mode sombre',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: isDark
                              ? AppColors.darkTextPrimary
                              : AppColors.lightTextPrimary)),
                  value: isDark,
                  activeColor: AppColors.accent,
                  onChanged: (_) => theme.toggle(),
                  dense: true,
                ),
              ),
            ),
          ],
        )),

        // ── Déconnexion ───────────────────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
          child: Container(
            decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.error.withOpacity(0.3))),
            child: ListTile(
              leading: const Icon(Icons.logout_rounded,
                  color: AppColors.error, size: 20),
              title: const Text('Se déconnecter',
                  style: TextStyle(
                      color: AppColors.error,
                      fontSize: 13,
                      fontWeight: FontWeight.w600)),
              dense: true,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
              onTap: () => _confirmerDeconnexion(context),
            ),
          ),
        ),
      ]),
    );
  }

  void _confirmerDeconnexion(BuildContext context) {
    Navigator.pop(context);
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Se déconnecter ?'),
        content: const Text(
            'Vous devrez vous reconnecter pour accéder à l\'application.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Annuler')),
          ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.error,
                  foregroundColor: Colors.white),
              onPressed: () async {
                // Lu avant la fermeture : le contexte du dialogue disparaît
                final auth = dialogContext.read<AuthProvider>();
                Navigator.pop(dialogContext);
                await auth.logout();
              },
              child: const Text('Déconnecter')),
        ],
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════
// ✅ CLOCHE NOTIFICATIONS DANS LE DRAWER
// Style adapté au fond sombre du header du drawer
// ══════════════════════════════════════════════════════════════

class _DrawerNotificationBell extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final count = context.watch<NotificationProvider>().nonLues;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        IconButton(
          icon: const Icon(
            Icons.notifications_rounded,
            color: Colors.white,
            size: 24,
          ),
          onPressed: () {
            Navigator.pop(context); // fermer le drawer
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const NotificationScreen()),
            );
          },
          tooltip: 'Notifications',
        ),
        if (count > 0)
          Positioned(
            top: 6,
            right: 6,
            child: IgnorePointer(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                width: count > 9 ? 18 : 16,
                height: 16,
                decoration: const BoxDecoration(
                  color: AppColors.error,
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: Text(
                    count > 99 ? '99+' : '$count',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// ══════════════════════════════════════════════════════════════
// DRAWER ITEM
// ══════════════════════════════════════════════════════════════

class _DrawerItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final int index;
  final int currentIndex;
  final VoidCallback onTap;

  const _DrawerItem({
    required this.icon,
    required this.label,
    required this.index,
    required this.currentIndex,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isActive = index == currentIndex;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: ListTile(
        leading: Icon(icon,
            color: isActive
                ? AppColors.accent
                : (isDark
                    ? AppColors.darkTextSecondary
                    : AppColors.lightTextSecondary),
            size: 20),
        title: Text(label,
            style: TextStyle(
                fontSize: 14,
                fontWeight: isActive ? FontWeight.w600 : FontWeight.w400,
                color: isActive
                    ? (isDark
                        ? AppColors.darkTextPrimary
                        : AppColors.lightTextPrimary)
                    : (isDark
                        ? AppColors.darkTextSecondary
                        : AppColors.lightTextSecondary))),
        selected: isActive,
        selectedTileColor: AppColors.accent.withOpacity(0.1),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        dense: true,
        onTap: onTap,
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════
// BOTTOM NAV ITEM
// ══════════════════════════════════════════════════════════════

class _NavBarItem extends StatelessWidget {
  final _NavItem item;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;

  const _NavBarItem({
    required this.item,
    required this.selected,
    required this.onTap,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final activeColor = isDark ? AppColors.accent : AppColors.primary;
    final inactiveColor =
        isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;

    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding:
              EdgeInsets.symmetric(horizontal: compact ? 4 : 8, vertical: 4),
          decoration: BoxDecoration(
            color: selected ? activeColor.withOpacity(0.1) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  child: Icon(
                    selected ? item.activeIcon : item.inactiveIcon,
                    key: ValueKey(selected),
                    color: selected ? activeColor : inactiveColor,
                    size: compact ? 20 : 22,
                  ),
                ),
                const SizedBox(height: 2),
                Text(item.label,
                    style: TextStyle(
                        fontSize: compact ? 8 : 9,
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.w400,
                        color: selected ? activeColor : inactiveColor),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
              ]),
        ),
      ),
    );
  }
}

/// Compte sans rôle « Employé » (administrateur, gestionnaire, caissier…) :
/// pas de commande de repas ni de jeux (le serveur refuserait).
class SansRoleEmploye extends StatelessWidget {
  const SansRoleEmploye({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.no_meals_outlined,
                  size: 56, color: Theme.of(context).hintColor),
              const SizedBox(height: 14),
              const Text('Commande de repas réservée aux employés',
                  key: Key('sans-role-employe'),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Text(
                  "Votre compte n'a pas le rôle « Employé » : il ne peut ni commander de repas ni participer "
                  "aux jeux. Demandez à un administrateur de vous l'ajouter si vous mangez à la cantine.",
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Theme.of(context).hintColor)),
            ]),
          ),
        ),
      );
}
