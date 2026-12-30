"""
Import des utilisateurs (Paramètres › Utilisateurs › Importer).

Le navigateur lit le fichier Excel / CSV et envoie ses lignes :
    POST /api/api/users/import/
    { "lignes": [{ "ligne": 2, "matricule": "01401", "nom": "…", "prenom": "…",
                   "agence": "…", "categorie": "…", "service": "", "poste": "",
                   "email": "", "telephone": "", "equipe": "", "roles": "",
                   "date_debut": "", "badge": "" }, …],
      "apercu": true,                 # rien n'est enregistré
      "mot_de_passe": "…",            # provisoire, obligatoire pour créer
      "mettre_a_jour": false }        # comptes existants : ignorés par défaut

Chaque ligne est contrôlée puis créée dans sa propre transaction : une ligne
en erreur n'empêche pas les autres. Les comptes créés reçoivent le mot de
passe provisoire et doivent le changer à leur première connexion.
"""
import re
import unicodedata
from datetime import datetime, time

from django.contrib.auth.hashers import make_password
from django.contrib.auth.models import Group
from django.core.exceptions import ValidationError as DjangoValidationError
from django.core.validators import validate_email
from django.db import transaction
from django.db.models import Q
from django.utils import timezone
from rest_framework.exceptions import ValidationError

from . import badges
from .models import (Agence, BadgeAcces, Categoriesalarie, Poste, Service, Statut, TypeEquipe, User,
                     UserAgence, UserCategoriesalarie, UserPoste, UserService)
from .permissions import (LIBELLES_ROLES, PRESTATAIRE_ROLES, ROLE_EMPLOYE, ROLE_SUPER_ADMIN,
                          is_super_admin)

MAX_LIGNES = 5000
_MATRICULE = re.compile(r'^[\w.@+-]{1,150}$')


def _cle(texte):
    """Comparaison souple : sans accents, casse ni espaces superflus."""
    t = unicodedata.normalize('NFD', str(texte or '')).encode('ascii', 'ignore').decode()
    return ' '.join(t.lower().replace('’', "'").split())


def _txt(ligne, champ, longueur=255):
    return str(ligne.get(champ) or '').strip()[:longueur]


def _date(texte):
    """Date de début : jj/mm/aaaa, aaaa-mm-jj ou vide (aujourd'hui)."""
    t = str(texte or '').strip()
    if not t:
        return timezone.localdate()
    t = t.split(' ')[0].split('T')[0]
    for fmt in ('%d/%m/%Y', '%d-%m-%Y', '%Y-%m-%d', '%d/%m/%y', '%d.%m.%Y'):
        try:
            return datetime.strptime(t, fmt).date()
        except ValueError:
            continue
    return None


class _Referentiels:
    """Agences, catégories, services, postes, équipes et rôles chargés une fois."""

    def __init__(self, par):
        self.agences = {}
        for a in Agence.objects.all():
            self.agences.setdefault(_cle(a.nom_agence), a)
        self.categories = {}
        for c in Categoriesalarie.objects.all():
            self.categories.setdefault(_cle(c.libelle), c)
        self.services = {}
        for s in Service.objects.all():
            self.services.setdefault(_cle(s.libelle_service), s)
        self.postes = {}
        for p in Poste.objects.all():
            self.postes.setdefault(_cle(p.libelle), []).append(p)
        self.equipes = {}
        for e in TypeEquipe.objects.all():
            self.equipes.setdefault(_cle(e.libelle), e)
        self.groupes = {g.name: g for g in Group.objects.all()}
        self.roles = {}
        for code, libelle in LIBELLES_ROLES.items():
            self.roles[_cle(code)] = code
            self.roles[_cle(libelle)] = code
        self.roles[_cle('employé')] = ROLE_EMPLOYE
        self.roles[_cle('Communication')] = 'communication'
        self.super_admin = is_super_admin(par)
        statuts = list(Statut.objects.order_by('id'))
        self.statut = next((s for s in statuts if _cle(s.libelle_statut) == 'actif'), None) \
            or next((s for s in statuts if 'actif' in _cle(s.libelle_statut)
                     and 'inactif' not in _cle(s.libelle_statut)), None) \
            or (statuts[0] if statuts else None)

    def poste(self, libelle, service):
        candidats = self.postes.get(_cle(libelle), [])
        if service is not None:
            dans = [p for p in candidats if p.service_id == service.id]
            if dans:
                return dans[0]
        return candidats[0] if len(candidats) == 1 or (candidats and service is None) else None

    def lire_roles(self, texte):
        """« Employé, Caissier » → (codes, erreur)."""
        codes = []
        for morceau in re.split(r'[,;/|+]', str(texte or '')):
            if not morceau.strip():
                continue
            code = self.roles.get(_cle(morceau))
            if code is None:
                return None, f"Rôle inconnu : « {morceau.strip()} »"
            if code in PRESTATAIRE_ROLES:
                return None, "Les comptes prestataires se créent un par un (rattachement au prestataire)"
            if code == ROLE_SUPER_ADMIN and not self.super_admin:
                return None, "Seul un super administrateur peut attribuer le rôle Super administrateur"
            if code not in self.groupes:
                return None, f"Rôle « {morceau.strip()} » absent de la base"
            if code not in codes:
                codes.append(code)
        return (codes or [ROLE_EMPLOYE]), None


def _controler(l, ref):
    """Valeurs lues et contrôlées d'une ligne, ou message d'erreur."""
    v = {
        'matricule': _txt(l, 'matricule', 150), 'nom': _txt(l, 'nom'), 'prenom': _txt(l, 'prenom'),
        'email': _txt(l, 'email', 254), 'telephone': _txt(l, 'telephone'),
        'badge': badges.normaliser(l.get('badge')) if str(l.get('badge') or '').strip() else '',
    }
    if not v['matricule']:
        return v, "Matricule manquant"
    if not _MATRICULE.match(v['matricule']):
        return v, "Matricule invalide (lettres, chiffres et . _ - @ + seulement, sans espace)"
    if not v['nom'] or not v['prenom']:
        return v, "Nom et prénom obligatoires"
    if v['email']:
        try:
            validate_email(v['email'])
        except DjangoValidationError:
            return v, "E-mail invalide"
    agence = _txt(l, 'agence')
    v['agence'] = ref.agences.get(_cle(agence)) if agence else None
    if not agence:
        return v, "Agence manquante"
    if v['agence'] is None:
        return v, f"Agence inconnue : « {agence} »"
    categorie = _txt(l, 'categorie')
    v['categorie'] = ref.categories.get(_cle(categorie)) if categorie else None
    if not categorie:
        return v, "Catégorie de salarié manquante"
    if v['categorie'] is None:
        return v, f"Catégorie inconnue : « {categorie} »"
    service = _txt(l, 'service')
    v['service'] = ref.services.get(_cle(service)) if service else None
    if service and v['service'] is None:
        return v, f"Service inconnu : « {service} »"
    poste = _txt(l, 'poste')
    v['poste'] = ref.poste(poste, v['service']) if poste else None
    if poste and v['poste'] is None:
        return v, f"Poste inconnu : « {poste} »"
    equipe = _txt(l, 'equipe')
    v['equipe'] = ref.equipes.get(_cle(equipe)) if equipe else None
    if equipe and v['equipe'] is None:
        return v, f"Équipe inconnue : « {equipe} »"
    v['roles_fournis'] = bool(_txt(l, 'roles'))
    v['roles'], err = ref.lire_roles(l.get('roles'))
    if err:
        return v, err
    v['date_debut'] = _date(l.get('date_debut'))
    if v['date_debut'] is None:
        return v, "Date de début invalide (jj/mm/aaaa attendu)"
    if v['badge'] and (len(v['badge']) < 4 or len(v['badge']) > 40 or not any(badges.valeurs(v['badge']))):
        return v, "Numéro de badge invalide"
    return v, None


def _affecter(user, modele, champ, objet, debut, statut, par):
    """Affectation en cours (agence, catégorie, service, poste) : rien si identique,
    sinon l'ancienne se termine la veille du début de la nouvelle."""
    if objet is None:
        return False
    maintenant = timezone.now()
    en_cours = list(modele.objects.filter(user=user)
                    .filter(Q(date_fin__isnull=True) | Q(date_fin__gte=maintenant)))
    if any(getattr(a, f'{champ}_id') == objet.id for a in en_cours):
        return False
    for a in en_cours:
        a.date_fin = max(debut, a.date_debut)
        a.user_updated = par
        a.save(update_fields=['date_fin', 'user_updated', 'updated_at'])
    modele.objects.create(user=user, **{champ: objet}, date_debut=debut, statut=statut,
                          user_created=par, user_updated=par)
    return True


def importer(lignes, par, apercu=True, mot_de_passe='', mettre_a_jour=False):
    if not isinstance(lignes, list) or not lignes:
        raise ValidationError({'lignes': "Le fichier ne contient aucune ligne."})
    if len(lignes) > MAX_LIGNES:
        raise ValidationError({'lignes': "5 000 lignes au plus par import."})
    ref = _Referentiels(par)
    if ref.statut is None:
        raise ValidationError({'detail': "Aucun statut n'est défini (Paramètres › Statuts)."})
    mot_de_passe = str(mot_de_passe or '')
    if mot_de_passe:
        from .serializers import validate_password_custom
        try:
            validate_password_custom(mot_de_passe)
        except DjangoValidationError as e:
            raise ValidationError({'mot_de_passe': e.messages})

    lignes = [l if isinstance(l, dict) else {} for l in lignes]
    matricules = {_txt(l, 'matricule', 150) for l in lignes} - {''}
    existants = {u.username.lower(): u for u in User.objects.filter(
        username__in=matricules | {m.lower() for m in matricules} | {m.upper() for m in matricules})}
    vus_mat, vus_badge = {}, {}
    controles, nb_creations = [], 0
    for i, l in enumerate(lignes, start=1):
        num = l.get('ligne') or i + 1
        v, err = _controler(l, ref)
        r = {'ligne': num, 'matricule': v['matricule'], 'nom': f"{v['prenom']} {v['nom']}".strip(),
             'agence': v['agence'].nom_agence if v.get('agence') else _txt(l, 'agence'),
             'badge': badges.masque(v['badge']) if v['badge'] else '', 'statut': 'erreur', 'resultat': err or ''}
        u = existants.get(v['matricule'].lower()) if v['matricule'] else None
        if not err and v['matricule'].lower() in vus_mat:
            err = r['resultat'] = f"Matricule en double (ligne {vus_mat[v['matricule'].lower()]})"
        if not err:
            vus_mat[v['matricule'].lower()] = num
        if not err and v['badge']:
            cles = {x for x in badges.valeurs(v['badge']) if x}
            double = next((vus_badge[x] for x in cles if x in vus_badge), None)
            if double is not None:
                err = r['resultat'] = f"Badge en double (ligne {double})"
            else:
                for x in cles:
                    vus_badge[x] = num
                autre = badges.trouver(v['badge'])
                if autre is not None and (u is None or autre.user_id != u.id):
                    err = r['resultat'] = f"Badge déjà associé à un autre compte ({autre.user.username})"
        if not err:
            if u is None:
                r['statut'], r['resultat'] = 'a_creer', "Sera créé"
                nb_creations += 1
            elif u.groups.filter(name__in=PRESTATAIRE_ROLES).exists() and not u.is_superuser:
                r['resultat'] = "Matricule déjà utilisé par un compte prestataire"
            elif not mettre_a_jour:
                r['statut'], r['resultat'] = 'ignore', "Compte existant : ignoré"
            elif u.groups.filter(name=ROLE_SUPER_ADMIN).exists() and not ref.super_admin:
                r['resultat'] = "Compte super administrateur : modification réservée aux super administrateurs"
            else:
                r['statut'], r['resultat'] = 'a_mettre_a_jour', "Sera mis à jour"
        controles.append((r, v, u))

    if not apercu and nb_creations and not mot_de_passe:
        raise ValidationError({'mot_de_passe': "Indiquez le mot de passe provisoire des nouveaux comptes."})

    if not apercu:
        empreinte = make_password(mot_de_passe) if nb_creations else None
        for r, v, u in controles:
            if r['statut'] not in ('a_creer', 'a_mettre_a_jour'):
                continue
            try:
                with transaction.atomic():
                    if r['statut'] == 'a_creer':
                        _creer(v, par, ref, empreinte)
                        r['statut'], r['resultat'] = 'cree', "Créé"
                    else:
                        modifie = _mettre_a_jour(u, v, par, ref)
                        r['statut'], r['resultat'] = ('mis_a_jour', "Mis à jour") if modifie \
                            else ('ignore', "Déjà à jour")
            except (ValidationError, DjangoValidationError) as e:
                detail = getattr(e, 'detail', None) or getattr(e, 'messages', None) or str(e)
                if isinstance(detail, dict):
                    detail = next(iter(detail.values()), detail)
                if isinstance(detail, list):
                    detail = detail[0] if detail else ''
                r['statut'], r['resultat'] = 'erreur', str(detail)

    res = [r for r, _, _ in controles]
    compte = {k: sum(1 for r in res if r['statut'] == k)
              for k in ('a_creer', 'a_mettre_a_jour', 'ignore', 'erreur', 'cree', 'mis_a_jour')}
    return {'apercu': apercu, 'total': len(res), 'lignes': res, **compte}


def _debut(d):
    return timezone.make_aware(datetime.combine(d, time.min))


def _creer(v, par, ref, empreinte):
    u = User(username=v['matricule'], nom=v['nom'], prenom=v['prenom'], first_name=v['prenom'][:150],
             last_name=v['nom'][:150], email=v['email'], contact=v['telephone'], statut=ref.statut,
             is_active=True, typeequipe=v['equipe'], doit_changer_mdp=True, password=empreinte,
             user_created=par, user_updated=par)
    u.save()
    u.groups.set([ref.groupes[c] for c in v['roles']])
    debut = _debut(v['date_debut'])
    for modele, champ in ((UserAgence, 'agence'), (UserCategoriesalarie, 'categoriesalarie'),
                          (UserService, 'service'), (UserPoste, 'poste')):
        objet = v['categorie'] if champ == 'categoriesalarie' else v.get(champ)
        _affecter(u, modele, champ, objet, debut, ref.statut, par)
    if v['badge']:
        badges.associer(u, v['badge'], par)
    return u


def _mettre_a_jour(u, v, par, ref):
    """Compte existant : identité et coordonnées renseignées, affectations qui changent,
    rôles ajoutés (jamais retirés), badge associé. Le mot de passe ne change pas."""
    champs = []
    for attr, val in (('nom', v['nom']), ('prenom', v['prenom']), ('email', v['email']),
                      ('contact', v['telephone'])):
        if val and getattr(u, attr) != val:
            setattr(u, attr, val)
            champs.append(attr)
    if v['equipe'] is not None and u.typeequipe_id != v['equipe'].id:
        u.typeequipe = v['equipe']
        champs.append('typeequipe')
    if champs:
        u.user_updated = par
        u.save(update_fields=champs + ['user_updated', 'updated_at'])
    modifie = bool(champs)
    debut = _debut(v['date_debut'])
    for modele, champ in ((UserAgence, 'agence'), (UserCategoriesalarie, 'categoriesalarie'),
                          (UserService, 'service'), (UserPoste, 'poste')):
        objet = v['categorie'] if champ == 'categoriesalarie' else v.get(champ)
        modifie |= _affecter(u, modele, champ, objet, debut, ref.statut, par)
    if v['roles_fournis']:
        actuels = set(u.groups.values_list('name', flat=True))
        manquants = [ref.groupes[c] for c in v['roles'] if c not in actuels]
        if manquants:
            u.groups.add(*manquants)
            modifie = True
    if v['badge'] and not BadgeAcces.objects.filter(user=u, statut='actif', numero=v['badge']).exists():
        if badges.trouver(v['badge']) is None or badges.trouver(v['badge']).user_id != u.id:
            badges.associer(u, v['badge'], par)
            modifie = True
    return modifie
