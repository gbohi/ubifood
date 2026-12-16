"""
Actualités : droits (rôles, exceptions), publication et validation, public par
agence, fichiers contrôlés et protégés, J'aime, commentaires et réponses,
signalements, modération, notifications, actualisation automatique.

Lancer : python manage.py test api.tests_actualites
"""
import shutil
import tempfile
from datetime import timedelta
from unittest.mock import patch

from django.contrib.auth.models import Group
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import override_settings
from django.utils import timezone

from .models import (
    Actualite, Agence, CommentaireActualite, DroitActualite, Notification, ParametresActualites, UserAgence,
)
from .tests import API, BaseAPITestCase, _synchrone

MEDIA = tempfile.mkdtemp()
PNG = b'\x89PNG\r\n\x1a\n' + b'\x00' * 64
PDF = b'%PDF-1.4\n' + b'x' * 64


@override_settings(MEDIA_ROOT=MEDIA, ACTUALITES_X_ACCEL=False)
@patch('api.signals._en_arriere_plan', _synchrone)
class ActualitesTests(BaseAPITestCase):

    @classmethod
    def tearDownClass(cls):
        super().tearDownClass()
        shutil.rmtree(MEDIA, ignore_errors=True)

    def setUp(self):
        self.rh = self.creer_user('rh1', 'employe')
        self.rh.groups.add(Group.objects.get_or_create(name='communication')[0])
        self.yop = Agence.objects.create(nom_agence='Yopougon')
        self.emp_yop = self.creer_user('empyop', 'employe')
        UserAgence.objects.create(user=self.emp_yop, agence=self.yop, statut=self.statut,
                                  date_debut=timezone.now() - timedelta(days=10))

    def publier(self, user, **data):
        with self.captureOnCommitCallbacks(execute=True):
            return self.client_pour(user).post(f'{API}/actualites/', data, format='multipart')

    def fil(self, user, **params):
        return self.client_pour(user).get(f'{API}/actualites/', params).data

    def test_droits_par_role_et_exceptions(self):
        d = lambda u: self.client_pour(u).get(f'{API}/actualites/droits/').data
        self.assertTrue(d(self.rh)['publier'] and d(self.rh)['moderer'])
        self.assertTrue(d(self.gestionnaire)['publier'] and not d(self.gestionnaire)['moderer'])
        self.assertFalse(d(self.employe)['publier'])
        DroitActualite.objects.create(user=self.gestionnaire, publier=False)
        self.assertFalse(d(self.gestionnaire)['publier'])
        self.assertEqual(self.publier(self.gestionnaire, texte='x').status_code, 403)
        # Retrait du droit pour tous les gestionnaires (réglage par rôle)
        p = ParametresActualites.charger()
        p.droits['gestionnaire']['publier'] = False
        p.save()
        DroitActualite.objects.all().delete()
        self.assertFalse(d(self.gestionnaire)['publier'])

    def test_publication_notifiee_et_public_par_agence(self):
        r = self.publier(self.rh, texte='Nous recrutons', agences=[self.yop.id],
                         fichiers=[SimpleUploadedFile('affiche.png', PNG), SimpleUploadedFile('poste.pdf', PDF)])
        self.assertEqual(r.status_code, 201, r.data)
        self.assertEqual((r.data['statut'], len(r.data['images']), len(r.data['documents'])), ('publiee', 1, 1))
        self.assertEqual([x['id'] for x in self.fil(self.emp_yop)['resultats']], [r.data['id']])
        self.assertEqual(self.fil(self.employe)['resultats'], [])         # autre agence
        self.assertTrue(Notification.objects.filter(user=self.emp_yop, type='actualite').exists())
        self.assertFalse(Notification.objects.filter(user=self.employe, type='actualite').exists())
        # Fichier : adresse signée, jamais sans signature
        url = r.data['documents'][0]['url']
        self.assertEqual(self.client.get(url.split('?')[0]).status_code, 403)
        self.assertEqual(self.client.get(url).status_code, 200)

    def test_fichier_lien_2_heures_ou_compte_connecte(self):
        import time
        from django.core import signing
        from rest_framework_simplejwt.tokens import AccessToken
        r = self.publier(self.rh, texte='Vidéo', agences=[self.yop.id], fichiers=[SimpleUploadedFile('poste.pdf', PDF)])
        doc = self.client_pour(self.emp_yop).get(f"{API}/actualites/{r.data['id']}/").data['documents'][0]
        url, nu = doc['url'], doc['url'].split('?')[0]
        # Lien nominatif : il porte l'identifiant de l'employé à qui il a été remis
        jeton = url.split('s=')[1]
        self.assertEqual(signing.loads(jeton, salt='actualites-fichier')['u'], self.emp_yop.id)
        self.assertEqual(self.client.get(url).status_code, 200)
        # Valable 2 heures, pas davantage
        maintenant = time.time()
        with patch('django.core.signing.time.time', return_value=maintenant + 2 * 3600 - 60):
            self.assertEqual(self.client.get(url).status_code, 200)
        with patch('django.core.signing.time.time', return_value=maintenant + 2 * 3600 + 60):
            self.assertEqual(self.client.get(url).status_code, 403)
        # Application mobile : le compte connecté suffit, sans lien signé
        jwt = lambda u: {'HTTP_AUTHORIZATION': f'Bearer {AccessToken.for_user(u)}'}
        self.assertEqual(self.client.get(nu, **jwt(self.emp_yop)).status_code, 200)
        # … à condition de pouvoir voir la publication (autre agence : refusé, même avec le lien)
        self.assertEqual(self.client.get(url, **jwt(self.employe)).status_code, 404)
        # Jeton invalide : on retombe sur le lien signé
        self.assertEqual(self.client.get(url, HTTP_AUTHORIZATION='Bearer faux').status_code, 200)
        self.assertEqual(self.client.get(nu, HTTP_AUTHORIZATION='Bearer faux').status_code, 403)

    def test_fichier_interdit(self):
        r = self.publier(self.rh, texte='x', fichiers=[SimpleUploadedFile('virus.pdf', b'MZ' + b'\x00' * 60)])
        self.assertEqual(r.status_code, 400)

    def test_employe_avec_validation(self):
        DroitActualite.objects.create(user=self.employe, publier=True, sans_validation=False)
        r = self.publier(self.employe, texte='Tournoi de foot samedi')
        self.assertEqual(r.data['statut'], 'en_attente')
        self.assertEqual(self.fil(self.employe2)['resultats'], [])
        self.assertTrue(Notification.objects.filter(user=self.rh, titre__contains='à valider').exists())
        m = self.client_pour(self.rh)
        self.assertEqual(len(m.get(f'{API}/actualites/moderation/').data['a_valider']), 1)
        self.assertEqual(m.post(f'{API}/actualites/{r.data["id"]}/moderer/', {'action': 'refuser'},
                                format='json').status_code, 400)               # motif obligatoire
        with self.captureOnCommitCallbacks(execute=True):
            v = m.post(f'{API}/actualites/{r.data["id"]}/moderer/', {'action': 'valider'}, format='json')
        self.assertEqual(v.data['statut'], 'publiee')
        self.assertTrue(Notification.objects.filter(user=self.employe, titre__contains='validée').exists())
        self.assertEqual(len(self.fil(self.employe2)['resultats']), 1)
        self.assertEqual(self.client_pour(self.employe2).get(f'{API}/actualites/moderation/').status_code, 403)

    def test_jaime_commentaires_reponses_et_actualisation(self):
        aid = self.publier(self.rh, texte='Bonne année').data['id']
        c1 = self.client_pour(self.employe)
        self.assertTrue(c1.post(f'{API}/actualites/{aid}/jaime/').data['moi_jaime'])
        debut = timezone.now().isoformat()
        with self.captureOnCommitCallbacks(execute=True):
            com = c1.post(f'{API}/actualites/{aid}/commentaires/', {'texte': 'Merci !'}, format='json').data
        self.assertTrue(Notification.objects.filter(user=self.rh, titre__contains='commenté').exists())
        with self.captureOnCommitCallbacks(execute=True):
            self.client_pour(self.rh).post(f'{API}/actualites/{aid}/commentaires/',
                                           {'texte': 'Avec plaisir', 'parent': com['id']}, format='json')
        self.assertTrue(Notification.objects.filter(user=self.employe, titre__contains='répondu').exists())
        # Un autre employé voit les nouveautés sans recharger la page
        c2 = self.client_pour(self.employe2)
        nouveaux = c2.get(f'{API}/actualites/{aid}/commentaires/', {'depuis': debut}).data
        self.assertEqual([x['texte'] for x in nouveaux['commentaires']], ['Merci !', 'Avec plaisir'])
        n = c2.get(f'{API}/actualites/nouveautes/', {'ids': str(aid), 'depuis': debut}).data
        self.assertEqual((n['maj'][0]['nb_jaime'], n['maj'][0]['nb_commentaires']), (1, 2))
        # Désactiver les J'aime et commentaires
        p = ParametresActualites.charger()
        p.jaime_actifs = p.commentaires_actifs = False
        p.save()
        self.assertEqual(c1.post(f'{API}/actualites/{aid}/jaime/').status_code, 400)
        self.assertEqual(c1.post(f'{API}/actualites/{aid}/commentaires/', {'texte': 'x'}, format='json').status_code, 400)

    def test_signalement_et_masquage(self):
        aid = self.publier(self.rh, texte='Info').data['id']
        com = self.client_pour(self.employe).post(f'{API}/actualites/{aid}/commentaires/', {'texte': 'Propos déplacés'},
                                                  format='json').data
        with self.captureOnCommitCallbacks(execute=True):
            r = self.client_pour(self.employe2).post(f'{API}/actualites/commentaires/{com["id"]}/signaler/',
                                                     {'motif': 'insulte'}, format='json')
        self.assertEqual(r.status_code, 201)
        m = self.client_pour(self.rh)
        sig = m.get(f'{API}/actualites/moderation/').data['signalements'][0]
        m.post(f'{API}/actualites/signalements/traiter/', {'ids': sig['ids'], 'action': 'masquer'}, format='json')
        self.assertTrue(CommentaireActualite.objects.get(pk=com['id']).masque)
        d = self.client_pour(self.employe2).get(f'{API}/actualites/{aid}/').data
        self.assertEqual(d['commentaires'], [])
        self.assertEqual(d['nb_commentaires'], 0)
        # Actualisation en direct : le commentaire masqué disparaît chez l'employé,
        # mais reste chez l'auteur de la publication / la modération
        hier = (timezone.now() - timedelta(days=1)).isoformat()
        self.assertEqual(self.client_pour(self.employe2).get(
            f'{API}/actualites/{aid}/commentaires/', {'depuis': hier}).data['ids'], [])
        self.assertEqual(m.get(f'{API}/actualites/{aid}/commentaires/', {'depuis': hier}).data['ids'], [com['id']])

    def test_programmee_puis_publiee_par_les_taches(self):
        from .actualites import publier_programmees
        demain = (timezone.now() + timedelta(days=1)).isoformat()
        aid = self.publier(self.rh, texte='Vœux', publie_le=demain).data['id']
        self.assertEqual(self.fil(self.employe)['resultats'], [])
        self.assertFalse(Notification.objects.filter(type='actualite').exists())
        Actualite.objects.filter(pk=aid).update(publie_le=timezone.now() - timedelta(minutes=1))
        self.assertEqual(publier_programmees(), 1)
        self.assertTrue(Notification.objects.filter(user=self.employe, type='actualite').exists())
        self.assertEqual(publier_programmees(), 0)                        # une seule fois

    def test_prestataire_sans_acces_et_desactivation(self):
        presta = self.creer_user('presta', 'employe')
        presta.groups.set([Group.objects.get_or_create(name='agent_comptoir')[0]])
        from .models import Prestataire
        presta.prestataire = Prestataire.objects.create(libelle='T', statut=self.statut, date_debut=timezone.now())
        presta.save()
        self.assertEqual(self.client_pour(presta).get(f'{API}/actualites/').status_code, 403)
        a = self.client_pour(self.admin)
        r = a.patch(f'{API}/actualites/parametres/', {'actif': False, 'categories': [{'libelle': 'Sport'}]}, format='json')
        self.assertEqual(r.status_code, 200, r.data)
        self.assertEqual([c['libelle'] for c in r.data['categories']], ['Sport'])
        self.assertEqual(self.client_pour(self.employe).get(f'{API}/actualites/').status_code, 403)
        self.assertEqual(self.client_pour(self.rh).patch(f'{API}/actualites/parametres/', {'actif': True},
                                                          format='json').status_code, 403)

    def test_gestionnaire_publie_pour_ses_agences(self):
        r = self.publier(self.gestionnaire, texte='Menu de Noël')
        self.assertEqual([a['id'] for a in r.data['agences']], [self.agence.id])
        self.assertEqual(self.publier(self.gestionnaire, texte='x', agences=[self.yop.id]).status_code, 400)
        self.assertEqual(self.fil(self.emp_yop)['resultats'], [])
