"""
Import des utilisateurs (Excel / CSV) et mot de passe provisoire à changer
à la première connexion.

Lancer : python manage.py test api.tests_import_utilisateurs
"""
from django.contrib.auth.models import Group
from django.urls import reverse
from rest_framework.test import APIClient

from .models import (BadgeAcces, Categoriesalarie, Fonction, Poste, Service, User, UserAgence,
                     UserCategoriesalarie, UserPoste)
from .tests import API, MDP, BaseAPITestCase

PROVISOIRE = 'Bienvenue#2027'


class ImportUtilisateursTests(BaseAPITestCase):

    @classmethod
    def setUpTestData(cls):
        super().setUpTestData()
        for nom in ('caissier', 'comptabilite', 'prestataire', 'gestion_badges'):
            Group.objects.get_or_create(name=nom)
        cls.cadre = Categoriesalarie.objects.create(libelle='Cadre')
        cls.agent = Categoriesalarie.objects.create(libelle='Agent de maîtrise')
        cls.service = Service.objects.create(libelle_service='Logistique')
        fonction = Fonction.objects.create(libelle='Préparateur')
        cls.poste = Poste.objects.create(libelle='Préparateur de commandes', service=cls.service, fonction=fonction)

    def ligne(self, **kw):
        base = {'ligne': 2, 'matricule': '02001', 'nom': 'Kouassi', 'prenom': 'Awa', 'agence': 'siege',
                'categorie': 'cadre'}
        base.update(kw)
        return base

    def envoyer(self, lignes, apercu=True, user=None, **kw):
        return self.client_pour(user or self.admin).post(
            f'{API}/users/import/', {'lignes': lignes, 'apercu': apercu, **kw}, format='json')

    def test_reserve_aux_administrateurs(self):
        r = self.envoyer([self.ligne()], user=self.gestionnaire)
        self.assertEqual(r.status_code, 403)

    def test_apercu_ne_cree_rien_et_signale_les_erreurs(self):
        lignes = [
            self.ligne(),
            self.ligne(ligne=3, matricule='02001'),                                  # double
            self.ligne(ligne=4, matricule='02002', agence='Abobo'),                   # agence inconnue
            self.ligne(ligne=5, matricule='02003', categorie=''),                     # catégorie manquante
            self.ligne(ligne=6, matricule='02004', email='pas-un-mail'),
            self.ligne(ligne=7, matricule='02005', roles='Employé, Pilote'),          # rôle inconnu
            self.ligne(ligne=8, matricule='02006', roles='prestataire'),
            self.ligne(ligne=9, matricule=self.employe.username),                     # existant : ignoré
            self.ligne(ligne=10, matricule='02007', date_debut='31/02/2027'),
        ]
        r = self.envoyer(lignes)
        self.assertEqual(r.status_code, 200, r.data)
        res = {l['ligne']: l for l in r.data['lignes']}
        self.assertEqual(res[2]['statut'], 'a_creer')
        self.assertIn('double', res[3]['resultat'])
        self.assertIn('Agence inconnue', res[4]['resultat'])
        self.assertIn('Catégorie', res[5]['resultat'])
        self.assertIn('E-mail', res[6]['resultat'])
        self.assertIn('Pilote', res[7]['resultat'])
        self.assertIn('prestataires', res[8]['resultat'])
        self.assertEqual(res[9]['statut'], 'ignore')
        self.assertIn('Date', res[10]['resultat'])
        self.assertEqual((r.data['a_creer'], r.data['ignore'], r.data['erreur']), (1, 1, 7))
        self.assertFalse(User.objects.filter(username='02001').exists())

    def test_creation_complete(self):
        lignes = [self.ligne(email='awa@ubipharm.ci', telephone='0700000002', equipe='jour',
                             service='logistique', poste='Préparateur de commandes',
                             roles='Employé; Caissier', date_debut='05/01/2027', badge='0012345678'),
                  self.ligne(ligne=3, matricule='02002', nom='Yao', prenom='Koffi', categorie='AGENT DE MAITRISE')]
        r = self.envoyer(lignes, apercu=False)
        self.assertEqual(r.status_code, 400)                           # mot de passe provisoire exigé
        self.assertIn('mot_de_passe', r.data)
        r = self.envoyer(lignes, apercu=False, mot_de_passe='faible')
        self.assertEqual(r.status_code, 400)
        r = self.envoyer(lignes, apercu=False, mot_de_passe=PROVISOIRE)
        self.assertEqual(r.status_code, 200, r.data)
        self.assertEqual(r.data['cree'], 2, r.data)
        self.assertNotIn('0012345678', str(r.data))                   # badge jamais renvoyé en clair
        u = User.objects.get(username='02001')
        self.assertTrue(u.doit_changer_mdp and u.check_password(PROVISOIRE) and u.is_active)
        self.assertEqual((u.nom, u.prenom, u.email, u.contact), ('Kouassi', 'Awa', 'awa@ubipharm.ci', '0700000002'))
        self.assertEqual(u.typeequipe, self.typeequipe)
        self.assertEqual(set(u.groups.values_list('name', flat=True)), {'employe', 'caissier'})
        self.assertEqual(UserAgence.objects.get(user=u).agence, self.agence)
        self.assertEqual(UserCategoriesalarie.objects.get(user=u).categoriesalarie, self.cadre)
        self.assertEqual(UserPoste.objects.get(user=u).poste, self.poste)
        self.assertEqual(UserAgence.objects.get(user=u).date_debut.date().isoformat(), '2027-01-05')
        self.assertEqual(BadgeAcces.objects.get(user=u, statut='actif').numero, '0012345678')
        k = User.objects.get(username='02002')
        self.assertEqual(list(k.groups.values_list('name', flat=True)), ['employe'])   # rôle par défaut
        self.assertEqual(UserCategoriesalarie.objects.get(user=k).categoriesalarie, self.agent)
        # Le même fichier une seconde fois : comptes existants ignorés
        r = self.envoyer(lignes, apercu=False, mot_de_passe=PROVISOIRE)
        self.assertEqual((r.data['cree'], r.data['ignore']), (0, 2))

    def test_badge_deja_associe_refuse(self):
        from . import badges
        badges.associer(self.employe, '0012345678', self.admin)
        r = self.envoyer([self.ligne(badge='00BC614E')])                # même badge en hexadécimal
        self.assertEqual(r.data['lignes'][0]['statut'], 'erreur')
        self.assertIn(self.employe.username, r.data['lignes'][0]['resultat'])

    def test_mise_a_jour_des_comptes_existants(self):
        UserCategoriesalarie.objects.create(user=self.employe, categoriesalarie=self.agent, statut=self.statut,
                                            date_debut=UserAgence.objects.get(user=self.employe).date_debut)
        ancien_hash = self.employe.password
        lignes = [self.ligne(matricule=self.employe.username, nom='Nouveau', categorie='Cadre', roles='caissier')]
        r = self.envoyer(lignes, mettre_a_jour=True)
        self.assertEqual(r.data['a_mettre_a_jour'], 1, r.data)
        r = self.envoyer(lignes, apercu=False, mettre_a_jour=True)      # pas de création : mot de passe inutile
        self.assertEqual(r.data['mis_a_jour'], 1, r.data)
        e = User.objects.get(pk=self.employe.pk)
        self.assertEqual(e.nom, 'Nouveau')
        self.assertEqual(e.password, ancien_hash)                       # mot de passe inchangé
        self.assertFalse(e.doit_changer_mdp)
        self.assertEqual(set(e.groups.values_list('name', flat=True)), {'employe', 'caissier'})  # ajouté, rien retiré
        cats = UserCategoriesalarie.objects.filter(user=e).order_by('id')
        self.assertIsNotNone(cats[0].date_fin)                          # ancienne catégorie terminée
        self.assertEqual((cats[1].categoriesalarie, cats[1].date_fin), (self.cadre, None))
        self.assertEqual(UserAgence.objects.filter(user=e).count(), 1)  # même agence : inchangée
        r = self.envoyer(lignes, apercu=False, mettre_a_jour=True)
        self.assertEqual(r.data['ignore'], 1, r.data)                   # déjà à jour

    def test_super_admin_reserve(self):
        r = self.envoyer([self.ligne(roles='Super administrateur')])
        self.assertIn('super administrateur', r.data['lignes'][0]['resultat'])
        r = self.envoyer([self.ligne(roles='super_admin')], user=self.super_admin)
        self.assertEqual(r.data['lignes'][0]['statut'], 'a_creer')


class MotDePasseProvisoireTests(BaseAPITestCase):

    def connexion(self, username, mdp):
        c = APIClient()
        r = c.post(reverse('token_obtain_pair'), {'username': username, 'password': mdp}, format='json')
        self.assertEqual(r.status_code, 200, r.data)
        c.credentials(HTTP_AUTHORIZATION=f"Bearer {r.data['access']}")
        return c

    def test_seuls_profil_mdp_et_deconnexion_tant_que_provisoire(self):
        User.objects.filter(pk=self.employe.pk).update(doit_changer_mdp=True)
        c = self.connexion(self.employe.username, MDP)
        me = c.get(f'{API}/users/me/')
        self.assertEqual(me.status_code, 200)
        self.assertTrue(me.data['doit_changer_mdp'])
        r = c.get(f'{API}/menus/')
        self.assertEqual(r.status_code, 403)
        self.assertEqual(r.data['code'], 'mot_de_passe_a_changer')
        self.assertEqual(c.patch(f'{API}/users/me/', {'mode_paiement_prefere': 'compte'},
                                 format='json').status_code, 403)
        url = f'{API}/users/{self.employe.id}/changer-mot-de-passe/'
        r = c.patch(url, {'old_password': MDP, 'password': MDP}, format='json')
        self.assertEqual(r.status_code, 400)                            # identique au provisoire
        r = c.patch(url, {'old_password': MDP, 'password': 'MonSecret#77'}, format='json')
        self.assertEqual(r.status_code, 200, r.data)
        self.employe.refresh_from_db()
        self.assertFalse(self.employe.doit_changer_mdp)
        self.assertEqual(c.get(f'{API}/menus/').status_code, 200)        # même jeton : tout est rouvert

    def test_compte_normal_non_concerne(self):
        c = self.connexion(self.employe.username, MDP)
        self.assertEqual(c.get(f'{API}/menus/').status_code, 200)
        self.assertFalse(c.get(f'{API}/users/me/').data['doit_changer_mdp'])
