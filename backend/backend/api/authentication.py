"""
Authentification JWT de l'API.

Un compte importé reçoit un mot de passe provisoire (User.doit_changer_mdp) :
tant qu'il ne l'a pas remplacé, seuls son profil (lecture), le changement de
son mot de passe, la déconnexion et l'enregistrement de son appareil pour
les notifications lui sont ouverts. Les autres appels sont
refusés avec le code « mot_de_passe_a_changer », que le web et le mobile
reconnaissent pour afficher l'écran de changement.
"""
import re

from rest_framework import exceptions
from rest_framework_simplejwt.authentication import JWTAuthentication

MESSAGE_MDP_A_CHANGER = ("Votre mot de passe est provisoire : choisissez votre propre mot de passe "
                         "pour continuer.")

CODE_MDP_A_CHANGER = 'mot_de_passe_a_changer'

# Profil (lecture), changement de mot de passe, déconnexion et enregistrement
# de l'appareil pour les notifications
_OUVERTS = re.compile(r'/(users/me|users/logout|users/\d+/changer-mot-de-passe|device-tokens)/?$')


class JWTAuthenticationUbiFood(JWTAuthentication):

    def authenticate(self, request):
        resultat = super().authenticate(request)
        if resultat is not None and getattr(resultat[0], 'doit_changer_mdp', False):
            ouvert = _OUVERTS.search(request.path)
            if not ouvert or (ouvert.group(1) == 'users/me' and request.method != 'GET'):
                raise exceptions.PermissionDenied({'detail': MESSAGE_MDP_A_CHANGER,
                                                   'code': CODE_MDP_A_CHANGER})
        return resultat
