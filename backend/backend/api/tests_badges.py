"""
Retrait par badge d'accès : numéros décimal / hexadécimal, association,
import, badge perdu, comptoir (validation automatique réglable, badge
obligatoire), employé.

Lancer : python manage.py test api.tests_badges
"""
from unittest.mock import patch

from . import badges as B
from .models import BadgeAcces, Commande, Notification, ParametresSociete, Retrait
from .tests import API, _EspacePrestataireBase, _synchrone


class BadgesTests(_EspacePrestataireBase):

    def test_numero_decimal_ou_hexadecimal(self):
        B.associer(self.employe, '0012345678', self.admin)           # décimal (liste de la sécurité)
        self.assertEqual(B.trouver('00BC614E').user, self.employe)    # même badge lu en hexadécimal
        self.assertEqual(B.trouver('00 bc 61 4e').user, self.employe)
        self.assertIsNone(B.trouver('999'))
        self.assertEqual(B.masque('0012345678'), '•••• 5678')

    def test_un_badge_un_employe_et_remplacement(self):
        b1 = B.associer(self.employe, 'A1B2C3D4', self.admin)
        with self.assertRaises(Exception):
            B.associer(self.employe2, 'a1:b2:c3:d4', self.admin)        # déjà à un autre
        b2 = B.associer(self.employe, 'FFEE0011', self.admin)
        b1.refresh_from_db()
        self.assertEqual((b1.statut, b2.statut), ('remplace', 'actif'))

    def test_droits_gestionnaire_et_actions(self):
        c = self.client_pour(self.gestionnaire)
        r = c.post(f'{API}/admin/badges/', {'user': self.employe.id, 'numero': '0012345678'}, format='json')
        self.assertEqual(r.status_code, 201, r.data)
        self.assertEqual(r.data['masque'], '•••• 5678')
        self.assertNotIn('0012345678', str(r.data))                    # numéro jamais renvoyé en clair
        bid = r.data['id']
        self.assertEqual(c.post(f'{API}/admin/badges/{bid}/perdu/').data['statut'], 'perdu')
        self.assertEqual(c.post(f'{API}/admin/badges/{bid}/reactiver/').data['statut'], 'actif')
        self.assertEqual(self.client_pour(self.employe2).post(f'{API}/admin/badges/',
                         {'user': self.employe.id, 'numero': '11112222'}, format='json').status_code, 403)
        sans = c.get(f'{API}/admin/badges/sans-badge/', {'tous': 1}).data
        self.assertNotIn(self.employe.id, [u['id'] for u in sans['sans_badge']])
        self.assertEqual(next(u for u in sans['employes'] if u['id'] == self.employe.id)['badge'], '•••• 5678')

    def test_import_apercu_puis_import(self):
        lignes = [{'ligne': 2, 'matricule': self.employe.username, 'numero': '0012345678'},
                  {'ligne': 3, 'matricule': 'inconnu', 'numero': '0099'},
                  {'ligne': 4, 'matricule': self.employe2.username, 'numero': '00BC614E'}]   # même badge
        c = self.client_pour(self.admin)
        r = c.post(f'{API}/admin/badges/import/', {'lignes': lignes, 'apercu': True}, format='json')
        self.assertEqual((r.data['a_associer'], r.data['erreurs']), (1, 2))
        self.assertIn('double', r.data['lignes'][2]['resultat'])
        self.assertFalse(BadgeAcces.objects.exists())
        c.post(f'{API}/admin/badges/import/', {'lignes': lignes}, format='json')
        self.assertEqual(BadgeAcces.objects.get().user, self.employe)

    def test_comptoir_badge_validation_auto_et_perdu(self):
        menu = self.menu_du_jour()
        Commande.objects.create(user=self.employe, menu=menu, plat=self.plat_a)
        b = B.associer(self.employe, '0012345678', self.admin)
        agent = self.client_pour(self.agent_a)
        r = agent.get(f'{API}/prestataire/comptoir/recherche/', {'carte': '00BC614E'})
        self.assertEqual(r.status_code, 200, r.data)
        self.assertTrue(r.data['validation_auto'])
        self.assertEqual(r.data['mode'], 'badge')
        ParametresSociete.objects.update(badge_validation_auto=False)
        self.assertFalse(agent.get(f'{API}/prestataire/comptoir/recherche/', {'carte': '0012345678'}).data['validation_auto'])
        with patch('api.signals._en_arriere_plan', _synchrone):
            v = agent.post(f'{API}/prestataire/comptoir/valider/', {'menu_id': menu.id, 'user_id': self.employe.id,
                                                                     'mode': 'badge'}, format='json')
        self.assertIn(v.status_code, (200, 201), v.data)
        self.assertEqual(Retrait.objects.get().mode, 'badge')
        self.assertEqual(agent.get(f'{API}/prestataire/comptoir/recherche/', {'carte': '777777'}).data['code'],
                         'badge_inconnu')
        B.changer_statut(b, 'perdu', self.employe)
        with patch('api.signals._en_arriere_plan', _synchrone):
            r = agent.get(f'{API}/prestataire/comptoir/recherche/', {'carte': '0012345678'})
        self.assertEqual((r.status_code, r.data['code']), (409, 'badge_perdu'))
        self.assertTrue(Notification.objects.filter(user=self.gestionnaire, titre__contains='Badge perdu').exists())

    def test_lecture_rapide_badge_sinon_qr(self):
        menu = self.menu_du_jour()
        Commande.objects.create(user=self.employe, menu=menu, plat=self.plat_a)
        B.associer(self.employe2, '0012345678', self.admin)
        agent = self.client_pour(self.agent_a)
        url = f'{API}/prestataire/comptoir/recherche/'
        r = agent.get(url, {'carte': self.employe.username, 'repli': 1})        # QR code (matricule)
        self.assertEqual((r.status_code, r.data['employe']['id'], r.data['mode']), (200, self.employe.id, None))
        r = agent.get(url, {'carte': '00BC614E', 'repli': 1})                   # badge
        self.assertEqual((r.data['employe']['id'], r.data['mode']), (self.employe2.id, 'badge'))
        self.assertEqual(agent.get(url, {'carte': '424242', 'repli': 1}).data['code'], 'badge_inconnu')

    def test_badge_obligatoire_refuse_qr_et_saisie(self):
        menu = self.menu_du_jour()
        Commande.objects.create(user=self.employe, menu=menu, plat=self.plat_a)
        ParametresSociete.charger()
        ParametresSociete.objects.update(badge_obligatoire=True)
        agent = self.client_pour(self.agent_a)
        self.assertEqual(agent.get(f'{API}/prestataire/comptoir/recherche/?badge=EMP1').data['code'], 'badge_obligatoire')
        r = agent.post(f'{API}/prestataire/comptoir/valider/', {'menu_id': menu.id, 'user_id': self.employe.id,
                                                                 'mode': 'scan'}, format='json')
        self.assertEqual(r.status_code, 400)

    def test_employe_declare_son_badge_perdu(self):
        B.associer(self.employe, '0012345678', self.admin)
        c = self.client_pour(self.employe)
        self.assertEqual(c.get(f'{API}/badge/').data['badge']['masque'], '•••• 5678')
        r = c.post(f'{API}/badge/perdu/')
        self.assertIsNone(r.data['badge'])
        self.assertEqual(r.data['perdu']['statut'], 'perdu')
        self.assertIsNone(B.trouver('0012345678'))


class FormatsBadgeTests(_EspacePrestataireBase):
    """Badge EM4100 0004252688 = 0040E410 (8H) = 064,58384 (W26) ; lecteur en AZERTY sans majuscule."""

    def test_azerty_sans_majuscule(self):
        self.assertEqual(B.corriger_azerty("ààà'é(é-__"), '0004252688')
        self.assertEqual(B.normaliser("ààà'é(é-__"), '0004252688')
        B.associer(self.employe, '0004252688', self.admin)
        self.assertEqual(B.trouver("ààà'é(é-__").user, self.employe)

    def test_w26_et_10d_meme_badge(self):
        self.assertEqual(B.normaliser('64, 58384'), '064,58384')
        self.assertEqual(B.format_numero('064,58384'), 'W26')
        self.assertEqual(B.format_numero('0004252688'), '10D')
        self.assertEqual(B.ecritures('0004252688'), {'10D': '0004252688', '8H': '0040E410', 'W26': '064,58384'})
        b = B.associer(self.employe, '064,58384', self.admin)          # liste de la sécurité en W26
        self.assertEqual(b.val_w26, '4252688')
        for lu in ('0004252688', '0040E410', '06458384', "ààà'é(é-__"):
            self.assertEqual(B.trouver(lu).user, self.employe, lu)
        with self.assertRaises(Exception):
            B.associer(self.employe2, '0004252688', self.admin)        # même badge, autre écriture

    def test_10d_avec_site_au_dela_de_24_bits(self):
        # Badge dont le 10D dépasse 24 bits : le W26 imprimé n'en garde que les 24 bits de poids faible
        B.associer(self.employe, '3221225472', self.admin)             # 0xC0000000
        B.associer(self.employe2, '1073807360', self.admin)            # 0x40010000 → W26 001,00000
        self.assertEqual(B.trouver('001,00000').user, self.employe2)

    def test_tester_le_lecteur(self):
        url = f'{API}/admin/badges/tester/'
        self.assertEqual(self.client_pour(self.employe).post(url, {'numero': '1'}, format='json').status_code, 403)
        g = self.client_pour(self.gestionnaire)
        r = g.post(url, {'numero': "ààà'é(é-__"}, format='json').data
        self.assertEqual((r['lisible'], r['format'], r['azerty'], r['resultat']), (True, '10D', True, 'inconnu'))
        self.assertEqual(r['ecritures']['W26'], '•••• 8384')
        B.associer(self.employe, '064,58384', self.admin)
        r = self.client_pour(self.admin).post(url, {'numero': '0004252688'}, format='json').data
        self.assertEqual((r['resultat'], r['employe']['matricule']), ('reconnu', self.employe.username))
        self.assertFalse(g.post(url, {'numero': '???'}, format='json').data['lisible'])

    def test_comptoir_lecture_azerty(self):
        menu = self.menu_du_jour()
        Commande.objects.create(user=self.employe, menu=menu, plat=self.plat_a)
        B.associer(self.employe, '064,58384', self.admin)
        r = self.client_pour(self.agent_a).get(f'{API}/prestataire/comptoir/recherche/', {'carte': "ààà'é(é-__"})
        self.assertEqual(r.status_code, 200, r.data)
        self.assertEqual(r.data['employe']['matricule'], self.employe.username)


class BadgeLuCommeSaisieTests(_EspacePrestataireBase):
    """Badge posé mais lu comme une saisie (?badge=) : reconnu comme badge, pas « matricule introuvable »."""

    def test_badge_recu_comme_matricule(self):
        menu = self.menu_du_jour()
        Commande.objects.create(user=self.employe, menu=menu, plat=self.plat_a)
        B.associer(self.employe, '064,58384', self.admin)
        agent = self.client_pour(self.agent_a)
        r = agent.get(f'{API}/prestataire/comptoir/recherche/', {'badge': '0004252688'})
        self.assertEqual(r.status_code, 200, r.data)
        self.assertEqual((r.data['employe']['matricule'], r.data['mode']), (self.employe.username, 'badge'))
        # Badge obligatoire : accepté aussi (c'est bien un badge)
        ParametresSociete.objects.update(badge_obligatoire=True)
        self.assertEqual(agent.get(f'{API}/prestataire/comptoir/recherche/', {'badge': '0004252688'}).status_code, 200)
        # Un vrai matricule reste un matricule
        ParametresSociete.objects.update(badge_obligatoire=False)
        r = agent.get(f'{API}/prestataire/comptoir/recherche/', {'badge': self.employe.username})
        self.assertEqual((r.status_code, r.data['mode']), (200, None))

    def test_badge_inconnu_recu_comme_matricule_reste_masque(self):
        agent = self.client_pour(self.agent_a)
        r = agent.get(f'{API}/prestataire/comptoir/recherche/', {'badge': '0009998877'})
        self.assertEqual((r.status_code, r.data['code']), (404, 'badge_inconnu'))
        self.assertNotIn('0009998877', r.data['detail'])
        self.assertIn('8877', r.data['detail'])
        # Un matricule inconnu garde son message
        r = agent.get(f'{API}/prestataire/comptoir/recherche/', {'badge': 'X999'})
        self.assertIn('matricule', r.data['detail'])


class RoleGestionBadgesTests(_EspacePrestataireBase):
    """Rôle « Gestion des badges » : badges des employés de ses agences, et rien d'autre."""

    def setUp(self):
        super().setUp()
        from django.contrib.auth.models import Group
        from django.utils import timezone
        from datetime import timedelta
        from .models import UserAgence
        self.securite = self.creer_user('securite', 'employe')
        self.securite.groups.set([Group.objects.get(name='gestion_badges')])
        UserAgence.objects.create(user=self.securite, agence=self.agence, statut=self.statut,
                                  date_debut=timezone.now() - timedelta(days=5))

    def test_gere_les_badges_de_son_agence_seulement(self):
        c = self.client_pour(self.securite)
        r = c.post(f'{API}/admin/badges/', {'user': self.employe.id, 'numero': '0012345678'}, format='json')
        self.assertEqual(r.status_code, 201, r.data)
        bid = r.data['id']
        self.assertEqual(c.post(f'{API}/admin/badges/{bid}/perdu/').data['statut'], 'perdu')
        self.assertEqual(c.get(f'{API}/admin/badges/', {'user': self.employe.id}).status_code, 200)
        # Autre agence : refusé
        self.assertEqual(c.post(f'{API}/admin/badges/', {'user': self.emp_yop.id, 'numero': '0011112222'},
                                format='json').status_code, 403)
        ids = [u['id'] for u in c.get(f'{API}/admin/badges/sans-badge/', {'tous': 1}).data['employes']]
        self.assertIn(self.employe.id, ids)
        self.assertNotIn(self.emp_yop.id, ids)
        self.assertEqual(c.post(f'{API}/admin/badges/tester/', {'numero': '0012345678'}).status_code, 200)
        r = c.post(f'{API}/admin/badges/import/', {'apercu': True, 'lignes': [
            {'ligne': 2, 'matricule': self.employe2.username, 'numero': '0099887766'}]}, format='json')
        self.assertEqual(r.status_code, 200, r.data)

    def test_aucun_autre_droit_de_gestion(self):
        c = self.client_pour(self.securite)
        for url in ('statistiques/', 'controle-retraits/', 'planning-equipes/'):
            self.assertEqual(c.get(f'{API}/{url}').status_code, 403, url)
        # Facturation : comme un employé, uniquement ses propres repas (aucun ici).
        r = c.get(f'{API}/facturation/')
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.data['total_repas'], 0, r.data)
        r = self.client_pour(self.admin).get(f'{API}/groups/', {'search': 'badges'})
        self.assertEqual(r.status_code, 200)

    def test_alerte_badge_perdu_presente_au_comptoir(self):
        menu = self.menu_du_jour()
        Commande.objects.create(user=self.employe, menu=menu, plat=self.plat_a)
        b = B.associer(self.employe, '0012345678', self.admin)
        B.changer_statut(b, 'perdu', self.employe)
        with patch('api.signals._en_arriere_plan', _synchrone):
            r = self.client_pour(self.agent_a).get(f'{API}/prestataire/comptoir/recherche/', {'carte': '0012345678'})
        self.assertEqual(r.data['code'], 'badge_perdu')
        self.assertTrue(Notification.objects.filter(user=self.securite, titre__contains='Badge perdu').exists())
