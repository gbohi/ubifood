"""
Actualités : fil d'actualités interne (web et mobile).

  - Publient : administrateurs, Communication / RH (rôle « communication »),
    gestionnaires (leurs agences) et, si l'administrateur l'active, les
    employés (avec validation). Droits par rôle (publier, sans validation,
    modérer) dans ParametresActualites.droits, exceptions par personne
    (DroitActualite). Prestataires et agents de comptoir : aucun accès.
  - Contenu : texte, images (10 au plus), une vidéo (fichier MP4 ou lien
    YouTube / Vimeo), documents PDF, Excel, Word. Fichiers contrôlés (vrai
    type, taille), servis par l'API avec une adresse signée (jamais publics).
  - Public : toutes les agences, ou certaines (réglage « restriction par agence »).
  - Publication programmée (publie_le) et retrait automatique (retirer_le).
  - J'aime et commentaires (réponses), désactivables partout ou par publication.
  - Modération : publications à valider, signalements, contenus masqués.
  - Notifications : nouvelle publication (public visé), commentaire sur sa
    publication, réponse à son commentaire, publication validée / refusée.
    Publications programmées : notifiées par les tâches planifiées.
  - Actualisation automatique : GET actualites/nouveautes/ et
    actualites/<id>/commentaires/?depuis= interrogés toutes les quelques
    secondes par le web et le mobile (pas besoin de rafraîchir).
"""
import logging
import re
from datetime import timedelta

from django.conf import settings
from django.core import signing
from django.db import transaction
from django.db.models import Count, Exists, F, OuterRef, Prefetch, Q
from django.http import FileResponse, HttpResponse
from django.shortcuts import get_object_or_404
from django.utils import timezone
from django.utils.dateparse import parse_datetime
from rest_framework import status
from rest_framework.exceptions import NotFound, PermissionDenied, ValidationError
from rest_framework.parsers import FormParser, JSONParser, MultiPartParser
from rest_framework.permissions import AllowAny, IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView
from rest_framework_simplejwt.authentication import JWTAuthentication

from .models import (
    Actualite, Agence, CategorieActualite, CommentaireActualite, DroitActualite, JaimeActualite,
    ParametresActualites, PieceActualite, SignalementActualite, User, VueActualite,
)
from .permissions import (
    LIBELLES_ROLES, ROLE_COMMUNICATION, ROLE_EMPLOYE, ROLE_GESTIONNAIRE, agences_gerees, get_roles,
    is_admin, is_compte_prestataire,
)

MAX_IMAGES = 10
MAX_DOCUMENTS = 5
IMAGE_MAX_MO = 10
SIGNATURE_SEL = 'actualites-fichier'
SIGNATURE_DUREE = 2 * 3600          # liens de fichiers valables 2 heures
VIDEO_HOTES = re.compile(r'^https?://(www\.|m\.)?(youtube\.com|youtu\.be|vimeo\.com|player\.vimeo\.com)/', re.I)


# ══════════════════════════════════════════════════════════════
# Droits
# ══════════════════════════════════════════════════════════════

def nom_complet(u):
    return f"{u.nom} {u.prenom}".strip() or u.username


def initiales(u):
    return ''.join(p[0] for p in f"{u.nom} {u.prenom}".split()[:2]).upper() or u.username[:2].upper()


def role_affiche(u):
    roles = get_roles(u)
    if is_admin(u):
        return LIBELLES_ROLES['admin']
    for r in (ROLE_COMMUNICATION, ROLE_GESTIONNAIRE, ROLE_EMPLOYE):
        if r in roles:
            return LIBELLES_ROLES[r]
    return ''


def droits(user, parametres=None):
    """Ce que l'utilisateur peut faire dans les actualités."""
    p = parametres or ParametresActualites.charger()
    if not user or not user.is_authenticated or is_compte_prestataire(user):
        return {'acces': False, 'publier': False, 'sans_validation': False, 'moderer': False,
                'epingler': False, 'administrer': False}
    roles = get_roles(user)
    cles = []
    if is_admin(user):
        cles.append('admin')
    if ROLE_COMMUNICATION in roles:
        cles.append('communication')
    if ROLE_GESTIONNAIRE in roles:
        cles.append('gestionnaire')
    if ROLE_EMPLOYE in roles:
        cles.append('employe')
    d = p.droits or {}
    publier = any(d.get(c, {}).get('publier') for c in cles)
    sans_validation = any(d.get(c, {}).get('publier') and d.get(c, {}).get('sans_validation') for c in cles)
    moderer = is_admin(user) or any(d.get(c, {}).get('moderer') for c in cles)
    exception = DroitActualite.objects.filter(user=user).first()
    if exception is not None:
        publier = exception.publier
        sans_validation = exception.publier and (exception.sans_validation or moderer)
    return {'acces': bool(p.actif) or is_admin(user), 'actif': bool(p.actif),
            'publier': bool(p.actif) and publier, 'sans_validation': sans_validation,
            'moderer': moderer, 'epingler': moderer, 'administrer': is_admin(user)}


def _exiger_acces(user, parametres=None):
    d = droits(user, parametres)
    if not d['acces']:
        raise PermissionDenied("Les actualités ne sont pas disponibles pour votre compte.")
    return d


def agences_de(user):
    from .jeux import agences_actuelles
    return agences_actuelles([user.id]).get(user.id, set())


def visibles(user, parametres=None, d=None):
    """Publications visibles dans le fil (publiées, en cours, du public de l'utilisateur)."""
    p = parametres or ParametresActualites.charger()
    d = d or droits(user, p)
    maintenant = timezone.now()
    qs = (Actualite.objects.filter(statut='publiee', publie_le__lte=maintenant)
          .filter(Q(retirer_le__isnull=True) | Q(retirer_le__gt=maintenant)))
    if p.restriction_agences and not d['moderer']:
        mes = agences_de(user)
        qs = qs.filter(Q(agences__isnull=True) | Q(agences__in=mes) | Q(auteur=user)).distinct()
    return qs


def peut_voir(user, a, d, p):
    if a.auteur_id == user.id or d['moderer']:
        return True
    return visibles(user, p, d).filter(pk=a.pk).exists()


# ══════════════════════════════════════════════════════════════
# Fichiers
# ══════════════════════════════════════════════════════════════

def type_fichier(f):
    """('image' | 'video' | 'document', extension) d'après le contenu réel, sinon ValidationError."""
    tete = f.read(16)
    f.seek(0)
    nom = (f.name or '').lower()
    ext = nom.rsplit('.', 1)[-1] if '.' in nom else ''
    if tete[:3] == b'\xff\xd8\xff' or tete[:8] == b'\x89PNG\r\n\x1a\n' or tete[:4] == b'GIF8' \
            or (tete[:4] == b'RIFF' and tete[8:12] == b'WEBP'):
        return 'image'
    if tete[4:8] == b'ftyp' and ext in ('mp4', 'm4v', 'mov'):
        return 'video'
    if tete[:4] == b'%PDF' and ext == 'pdf':
        return 'document'
    if tete[:4] == b'PK\x03\x04' and ext in ('docx', 'xlsx', 'pptx'):
        return 'document'
    if tete[:8] == b'\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1' and ext in ('doc', 'xls', 'ppt'):
        return 'document'
    if ext == 'csv':
        return 'document'
    raise ValidationError({'fichiers': f"« {f.name} » : type de fichier non autorisé "
                                       "(images, vidéo MP4, PDF, Word, Excel, PowerPoint)."})


def verifier_fichiers(fichiers, p, existants=None):
    """Contrôle type, taille et nombre ; renvoie [(fichier, type)]."""
    existants = existants or {'image': 0, 'video': 0, 'document': 0}
    res = []
    nb = dict(existants)
    for f in fichiers:
        t = type_fichier(f)
        mo = f.size / (1024 * 1024)
        if t == 'image' and mo > IMAGE_MAX_MO:
            raise ValidationError({'fichiers': f"« {f.name} » : {IMAGE_MAX_MO} Mo au plus par image."})
        if t == 'video':
            if not p.videos_hebergees:
                raise ValidationError({'fichiers': "Les vidéos hébergées sont désactivées : utilisez un lien YouTube ou Vimeo."})
            if mo > p.video_max_mo:
                raise ValidationError({'fichiers': f"« {f.name} » : {p.video_max_mo} Mo au plus pour une vidéo."})
        if t == 'document' and mo > p.document_max_mo:
            raise ValidationError({'fichiers': f"« {f.name} » : {p.document_max_mo} Mo au plus par document."})
        nb[t] += 1
        res.append((f, t))
    if nb['image'] > MAX_IMAGES:
        raise ValidationError({'fichiers': f"{MAX_IMAGES} images au plus par publication."})
    if nb['video'] > 1:
        raise ValidationError({'fichiers': "Une seule vidéo par publication."})
    if nb['document'] > MAX_DOCUMENTS:
        raise ValidationError({'fichiers': f"{MAX_DOCUMENTS} documents au plus par publication."})
    return res


journal = logging.getLogger('ubifood.actualites')


def url_fichier(request, piece):
    """Lien signé valable 2 heures, nominatif (identifiant de l'utilisateur à qui il a été remis)."""
    uid = getattr(getattr(request, 'user', None), 'id', None)
    jeton = signing.dumps({'p': piece.id, 'u': uid}, salt=SIGNATURE_SEL)
    chemin = f"/api/api/actualites/fichiers/{piece.id}/?s={jeton}"
    return request.build_absolute_uri(chemin) if request is not None else chemin


def video_embed(lien):
    if not lien:
        return None
    m = re.search(r'(?:youtube\.com/(?:watch\?v=|embed/|shorts/)|youtu\.be/)([\w-]{6,})', lien)
    if m:
        return {'source': 'youtube', 'id': m.group(1), 'embed': f"https://www.youtube-nocookie.com/embed/{m.group(1)}",
                'miniature': f"https://i.ytimg.com/vi/{m.group(1)}/hqdefault.jpg"}
    m = re.search(r'vimeo\.com/(?:video/)?(\d+)', lien)
    if m:
        return {'source': 'vimeo', 'id': m.group(1), 'embed': f"https://player.vimeo.com/video/{m.group(1)}",
                'miniature': None}
    return {'source': 'lien', 'id': None, 'embed': None, 'miniature': None}


class FichierView(APIView):
    """GET actualites/fichiers/<id>/?s=SIGNATURE[&telecharger=1] : fichier d'une publication."""
    permission_classes = [AllowAny]
    authentication_classes = []

    @staticmethod
    def _utilisateur(request):
        """Compte connecté (en-tête Authorization de l'application mobile), sinon None."""
        try:
            res = JWTAuthentication().authenticate(request._request)
        except Exception:
            return None
        return res[0] if res else None

    def get(self, request, pk):
        piece = get_object_or_404(PieceActualite.objects.select_related('actualite'), pk=pk)
        user = self._utilisateur(request)
        if user is not None:
            # Application mobile : le compte connecté doit pouvoir voir la publication
            p = ParametresActualites.charger()
            d = droits(user, p)
            if not d['acces'] or not peut_voir(user, piece.actualite, d, p):
                raise NotFound("Fichier introuvable.")
        else:
            # Navigateur : lien signé, nominatif, valable 2 heures
            try:
                donnees = signing.loads(request.query_params.get('s') or '', salt=SIGNATURE_SEL,
                                        max_age=SIGNATURE_DUREE)
            except signing.BadSignature:
                raise PermissionDenied("Lien expiré : rechargez la page.")
            if donnees.get('p') != pk:
                raise PermissionDenied("Lien invalide.")
            if request.META.get('HTTP_RANGE', 'bytes=0-').startswith('bytes=0-'):
                journal.info("Fichier d'actualité %s ouvert par lien (remis à l'utilisateur %s)", pk, donnees.get('u'))
        telecharger = request.query_params.get('telecharger') in ('1', 'true')
        if telecharger:
            PieceActualite.objects.filter(pk=pk).update(telechargements=F('telechargements') + 1)
        if getattr(settings, 'ACTUALITES_X_ACCEL', False):
            # Nginx sert le fichier (lecture partielle des vidéos, sans passer par Django)
            r = HttpResponse()
            r['X-Accel-Redirect'] = '/prive-actualites/' + piece.fichier.name.split('actualites_prive/', 1)[-1]
            r['Content-Type'] = ''
        else:
            r = FileResponse(piece.fichier.open('rb'))
        nom = piece.nom.replace('"', '')
        r['Content-Disposition'] = f'{"attachment" if telecharger else "inline"}; filename="{nom}"'
        r['Cache-Control'] = 'private, max-age=3600'
        return r


# ══════════════════════════════════════════════════════════════
# Représentation
# ══════════════════════════════════════════════════════════════

def auteur_json(u):
    photo = None
    if getattr(u, 'photo', None):
        try:
            photo = u.photo.url
        except ValueError:
            photo = None
    return {'id': u.id, 'nom': nom_complet(u), 'initiales': initiales(u), 'role': role_affiche(u), 'photo_url': photo}


def _avec_compteurs(qs, user):
    return (qs.select_related('auteur', 'categorie').prefetch_related('agences', 'pieces')
            .annotate(nb_jaime=Count('jaimes', filter=Q(jaimes__commentaire__isnull=True), distinct=True),
                      nb_commentaires=Count('commentaires', filter=Q(commentaires__masque=False), distinct=True),
                      moi_jaime=Exists(JaimeActualite.objects.filter(actualite=OuterRef('pk'), user=user,
                                                                     commentaire__isnull=True))))


def actualite_json(a, user, d, p, request=None, statistiques=False):
    auteur = a.auteur_id == user.id
    pieces = list(a.pieces.all())
    rep = {
        'id': a.id, 'auteur': auteur_json(a.auteur), 'texte': a.texte,
        'categorie': {'id': a.categorie_id, 'libelle': a.categorie.libelle} if a.categorie_id else None,
        'agences': [{'id': ag.id, 'nom': ag.nom_agence} for ag in a.agences.all()],
        'statut': a.statut, 'statut_libelle': a.get_statut_display(),
        'publie_le': a.publie_le.isoformat(), 'retirer_le': a.retirer_le.isoformat() if a.retirer_le else None,
        'programmee': a.statut == 'publiee' and a.publie_le > timezone.now(),
        'epinglee': a.epinglee,
        'jaime_actifs': bool(p.jaime_actifs and a.jaime_actifs),
        'commentaires_actifs': bool(p.commentaires_actifs and a.commentaires_actifs),
        'jaime_actifs_publication': a.jaime_actifs, 'commentaires_actifs_publication': a.commentaires_actifs,
        'nb_jaime': getattr(a, 'nb_jaime', None) if getattr(a, 'nb_jaime', None) is not None
        else a.jaimes.filter(commentaire__isnull=True).count(),
        'nb_commentaires': getattr(a, 'nb_commentaires', None) if getattr(a, 'nb_commentaires', None) is not None
        else a.commentaires.filter(masque=False).count(),
        'moi_jaime': bool(getattr(a, 'moi_jaime', False)),
        'images': [{'id': x.id, 'nom': x.nom, 'url': url_fichier(request, x)} for x in pieces if x.type == 'image'],
        'video': next(({'id': x.id, 'nom': x.nom, 'taille': x.taille, 'url': url_fichier(request, x)}
                       for x in pieces if x.type == 'video'), None),
        'video_lien': a.video_lien or None, 'video_embed': video_embed(a.video_lien),
        'documents': [{'id': x.id, 'nom': x.nom, 'taille': x.taille, 'url': url_fichier(request, x)}
                      for x in pieces if x.type == 'document'],
        'est_auteur': auteur,
        'peut_modifier': auteur and a.statut in ('brouillon', 'en_attente', 'publiee', 'refusee'),
        'peut_supprimer': auteur or d['moderer'],
        'peut_moderer': d['moderer'],
        'motif_refus': a.motif_refus if (auteur or d['moderer']) else '',
        'notifier': a.notifier,
    }
    if statistiques and (auteur or d['moderer']):
        rep['statistiques'] = {'vues': a.vues.count(),
                               'telechargements': sum(x.telechargements for x in pieces)}
    return rep


def commentaire_json(c, user, d, a):
    return {
        'id': c.id, 'actualite_id': c.actualite_id, 'parent_id': c.parent_id, 'auteur': auteur_json(c.auteur),
        'texte': c.texte if (not c.masque or d['moderer']) else '', 'masque': c.masque,
        'created_at': c.created_at.isoformat(), 'modifie': (c.updated_at - c.created_at) > timedelta(seconds=5),
        'nb_jaime': getattr(c, 'nb_jaime', 0), 'moi_jaime': bool(getattr(c, 'moi_jaime', False)),
        'peut_modifier': c.auteur_id == user.id and not c.masque,
        'peut_supprimer': c.auteur_id == user.id or d['moderer'],
        'peut_masquer': d['moderer'] or a.auteur_id == user.id,
    }


def _ids_commentaires_visibles(a, user, d):
    """Identifiants des commentaires que l'utilisateur voit (même règle que _commentaires)."""
    qs = a.commentaires.all()
    if not d['moderer'] and a.auteur_id != user.id:
        qs = qs.filter(masque=False)
    return qs.values_list('id', flat=True)


def _commentaires(a, user, d, depuis=None):
    qs = (a.commentaires.select_related('auteur')
          .annotate(nb_jaime=Count('jaimes', distinct=True),
                    moi_jaime=Exists(JaimeActualite.objects.filter(commentaire=OuterRef('pk'), user=user))))
    if not d['moderer'] and a.auteur_id != user.id:
        qs = qs.filter(masque=False)
    if depuis is not None:
        qs = qs.filter(Q(created_at__gt=depuis) | Q(updated_at__gt=depuis))
    return [commentaire_json(c, user, d, a) for c in qs.order_by('created_at', 'id')]


# ══════════════════════════════════════════════════════════════
# Notifications
# ══════════════════════════════════════════════════════════════

def ids_moderateurs(p=None):
    """Comptes qui modèrent : administrateurs, rôles « modérer », sans requête par personne."""
    from .permissions import PRESTATAIRE_ROLES
    p = p or ParametresActualites.charger()
    groupes = {'admin', 'super_admin'}
    for role, d in (p.droits or {}).items():
        if d.get('moderer'):
            groupes |= {'admin', 'super_admin'} if role == 'admin' else {role}
    return set(User.objects.filter(is_active=True).filter(Q(is_superuser=True) | Q(groups__name__in=groupes))
               .exclude(groups__name__in=PRESTATAIRE_ROLES).values_list('id', flat=True))


def _public(a):
    """Destinataires d'une publication : comptes actifs (hors prestataires) de son public."""
    from .permissions import PRESTATAIRE_ROLES
    qs = User.objects.filter(is_active=True).exclude(groups__name__in=PRESTATAIRE_ROLES).exclude(pk=a.auteur_id)
    p = ParametresActualites.charger()
    agences = set(a.agences.values_list('id', flat=True))
    if p.restriction_agences and agences:
        from .jeux import agences_actuelles
        ids = list(qs.values_list('id', flat=True))
        par_user = agences_actuelles(ids)
        moderateurs = ids_moderateurs(p)
        ids = [i for i in ids if par_user.get(i, set()) & agences or i in moderateurs]
        qs = User.objects.filter(pk__in=ids)
    return qs.distinct()


def _envoyer(users, titre, message, donnees):
    from .fcm_service import envoyer_notification_user
    for u in users:
        envoyer_notification_user(user=u, titre=titre, message=message, type_notif='actualite', donnees=donnees)


def _en_fond(fonction, *args):
    from .signals import _en_arriere_plan
    _en_arriere_plan(fonction, *args)


def _extrait(texte, n=90):
    t = ' '.join((texte or '').replace('**', '').split())
    return t if len(t) <= n else t[:n - 1] + '…'


def notifier_publication(a):
    """Nouvelle publication : son public (une seule fois)."""
    p = ParametresActualites.charger()
    with transaction.atomic():
        nb = Actualite.objects.filter(pk=a.pk, notifiee=False).update(notifiee=True)
    if not nb or not (p.notifier_publication and a.notifier and p.actif):
        return 0
    users = list(_public(a))
    titre = f"📰 {a.categorie.libelle if a.categorie_id else 'Actualité'} · {nom_complet(a.auteur)}"
    _en_fond(_envoyer, users, titre, _extrait(a.texte) or 'Nouvelle publication',
             {'ecran': 'actualites', 'actualite_id': a.id})
    return len(users)


def publier_programmees():
    """Tâches planifiées : notifie les publications programmées arrivées à leur heure."""
    n = 0
    for a in Actualite.objects.filter(statut='publiee', notifiee=False, publie_le__lte=timezone.now()) \
            .select_related('auteur', 'categorie'):
        notifier_publication(a)
        n += 1
    return n


def notifier_commentaire(c):
    a = c.actualite
    cibles = {}
    if a.auteur_id != c.auteur_id:
        cibles[a.auteur_id] = (f"💬 {nom_complet(c.auteur)} a commenté votre publication", _extrait(c.texte))
    if c.parent_id and c.parent.auteur_id not in (c.auteur_id,):
        cibles[c.parent.auteur_id] = (f"↩️ {nom_complet(c.auteur)} vous a répondu", _extrait(c.texte))
    for uid, (titre, message) in cibles.items():
        _en_fond(_envoyer, list(User.objects.filter(pk=uid, is_active=True)), titre, message,
                 {'ecran': 'actualites', 'actualite_id': a.id, 'commentaire_id': c.id})


def _moderateurs():
    return list(User.objects.filter(pk__in=ids_moderateurs()))


# ══════════════════════════════════════════════════════════════
# Écriture
# ══════════════════════════════════════════════════════════════

def _booleen(v, defaut):
    if v is None or v == '':
        return defaut
    return str(v).lower() in ('1', 'true', 'oui', 'on')


def _date(v, champ):
    if v in (None, ''):
        return None
    dt = parse_datetime(str(v))
    if dt is None:
        raise ValidationError({champ: "Date et heure invalides."})
    return timezone.make_aware(dt) if timezone.is_naive(dt) else dt


def _liste_ids(request, cle):
    if hasattr(request.data, 'getlist'):
        valeurs = request.data.getlist(cle) or request.data.getlist(cle + '[]')
        if len(valeurs) == 1 and isinstance(valeurs[0], str) and ',' in valeurs[0]:
            valeurs = valeurs[0].split(',')
    else:
        valeurs = request.data.get(cle) or []
    try:
        return [int(v) for v in valeurs if str(v).strip()]
    except (TypeError, ValueError):
        raise ValidationError({cle: "Liste d'identifiants invalide."})


def _appliquer(a, request, d, p, creation):
    """Champs communs création / modification ; renvoie (agences, fichiers vérifiés)."""
    data = request.data
    if 'texte' in data or creation:
        a.texte = str(data.get('texte') or '').strip()[:5000]
    if 'categorie' in data:
        cid = data.get('categorie')
        a.categorie = (CategorieActualite.objects.filter(pk=int(cid), actif=True).first()
                       if str(cid or '').isdigit() else None)
    if 'video_lien' in data:
        lien = str(data.get('video_lien') or '').strip()
        if lien and (not p.liens_video or not VIDEO_HOTES.match(lien)):
            raise ValidationError({'video_lien': "Lien vidéo YouTube ou Vimeo attendu." if p.liens_video
                                   else "Les liens vidéo sont désactivés."})
        a.video_lien = lien
    for champ in ('jaime_actifs', 'commentaires_actifs', 'notifier'):
        if champ in data:
            setattr(a, champ, _booleen(data.get(champ), True))
    if 'epinglee' in data and d['epingler']:
        a.epinglee = _booleen(data.get('epinglee'), False)
    if 'publie_le' in data:
        a.publie_le = _date(data.get('publie_le'), 'publie_le') or timezone.now()
    if 'retirer_le' in data:
        a.retirer_le = _date(data.get('retirer_le'), 'retirer_le')
    if a.retirer_le and a.retirer_le <= a.publie_le:
        raise ValidationError({'retirer_le': "La date de retrait doit suivre la date de publication."})
    agences = None
    if 'agences' in data or creation:
        ids = _liste_ids(request, 'agences') if p.restriction_agences else []
        agences = list(Agence.objects.filter(pk__in=ids))
        if len(agences) != len(set(ids)):
            raise ValidationError({'agences': "Agence inconnue."})
        if not d['moderer'] and ROLE_GESTIONNAIRE in get_roles(request.user) and not is_admin(request.user) \
                and p.restriction_agences:
            # Un gestionnaire publie pour ses agences
            mes = agences_gerees(request.user) or set()
            if not agences:
                agences = list(Agence.objects.filter(pk__in=mes))
            elif any(ag.id not in mes for ag in agences):
                raise ValidationError({'agences': "Vous ne pouvez publier que pour vos agences."})
    fichiers = request.FILES.getlist('fichiers') if hasattr(request, 'FILES') else []
    existants = {'image': 0, 'video': 0, 'document': 0}
    if a.pk:
        for t in a.pieces.values_list('type', flat=True):
            existants[t] += 1
    verifies = verifier_fichiers(fichiers, p, existants)
    return agences, verifies


def _enregistrer_pieces(a, verifies):
    debut = (a.pieces.order_by('-ordre').values_list('ordre', flat=True).first() or 0) + 1
    for i, (f, t) in enumerate(verifies):
        PieceActualite.objects.create(actualite=a, fichier=f, type=t, nom=(f.name or 'fichier')[:255],
                                      taille=f.size, ordre=debut + i)


# ══════════════════════════════════════════════════════════════
# Vues
# ══════════════════════════════════════════════════════════════

class _Base(APIView):
    permission_classes = [IsAuthenticated]

    def initial(self, request, *args, **kwargs):
        super().initial(request, *args, **kwargs)
        self.p = ParametresActualites.charger()
        self.d = _exiger_acces(request.user, self.p)

    def actualite(self, pk, voir=True):
        a = get_object_or_404(Actualite.objects.select_related('auteur', 'categorie'), pk=pk)
        if voir and not peut_voir(self.request.user, a, self.d, self.p):
            raise NotFound("Publication introuvable.")
        return a


class ActualitesView(_Base):
    """
    GET  actualites/?categorie=&agence=&q=&mes=1&page=&page_size=   fil (épinglées d'abord)
    POST actualites/ (multipart) texte, categorie, agences, video_lien, fichiers, publie_le,
         retirer_le, jaime_actifs, commentaires_actifs, epinglee, notifier, brouillon
    """
    parser_classes = [MultiPartParser, FormParser, JSONParser]

    def get(self, request):
        q = request.query_params
        if q.get('mes') in ('1', 'true'):
            qs = Actualite.objects.filter(auteur=request.user)
        else:
            if not self.p.actif:
                return Response({'resultats': [], 'total': 0, 'page': 1, 'nb_pages': 1, 'maintenant':
                                 timezone.now().isoformat(), 'inactif': True})
            qs = visibles(request.user, self.p, self.d)
        if str(q.get('categorie') or '').isdigit():
            qs = qs.filter(categorie_id=int(q['categorie']))
        if str(q.get('agence') or '').isdigit():
            qs = qs.filter(Q(agences__isnull=True) | Q(agences__id=int(q['agence']))).distinct()
        terme = (q.get('q') or '').strip()
        if terme:
            qs = qs.filter(Q(texte__icontains=terme) | Q(auteur__nom__icontains=terme)
                           | Q(auteur__prenom__icontains=terme) | Q(pieces__nom__icontains=terme)).distinct()
        taille = min(max(int(q.get('page_size') or 10), 1), 50) if str(q.get('page_size') or '10').isdigit() else 10
        page = max(int(q.get('page') or 1), 1) if str(q.get('page') or '1').isdigit() else 1
        total = qs.count()
        lignes = list(_avec_compteurs(qs.order_by('-epinglee', '-publie_le', '-id'), request.user)
                      [(page - 1) * taille: page * taille])
        return Response({
            'resultats': [actualite_json(a, request.user, self.d, self.p, request) for a in lignes],
            'total': total, 'page': page, 'nb_pages': max(1, -(-total // taille)),
            'maintenant': timezone.now().isoformat(),
        })

    def post(self, request):
        if not self.d['publier']:
            raise PermissionDenied("Vous n'avez pas le droit de publier.")
        a = Actualite(auteur=request.user)
        brouillon = _booleen(request.data.get('brouillon'), False)
        with transaction.atomic():
            agences, verifies = _appliquer(a, request, self.d, self.p, creation=True)
            if not a.texte and not verifies and not a.video_lien:
                raise ValidationError({'texte': "Écrivez un texte ou ajoutez une image, une vidéo ou un document."})
            a.statut = 'brouillon' if brouillon else ('publiee' if self.d['sans_validation'] else 'en_attente')
            if a.statut != 'publiee':
                a.epinglee = False
            a.save()
            a.agences.set(agences or [])
            _enregistrer_pieces(a, verifies)
        if a.statut == 'publiee' and a.publie_le <= timezone.now():
            transaction.on_commit(lambda: notifier_publication(a))
        elif a.statut == 'en_attente':
            mods = _moderateurs()
            transaction.on_commit(lambda: _en_fond(
                _envoyer, mods, "🕓 Publication à valider",
                f"{nom_complet(request.user)} : {_extrait(a.texte, 70) or 'nouvelle publication'}",
                {'ecran': 'actualites_moderation', 'actualite_id': a.id}))
        a = _avec_compteurs(Actualite.objects.filter(pk=a.pk), request.user).get()
        return Response(actualite_json(a, request.user, self.d, self.p, request), status=status.HTTP_201_CREATED)


class ActualiteView(_Base):
    """GET / PATCH (multipart, + supprimer_pieces=1,2) / DELETE actualites/<id>/"""
    parser_classes = [MultiPartParser, FormParser, JSONParser]

    def get(self, request, pk):
        a = self.actualite(pk)
        if a.statut == 'publiee':
            VueActualite.objects.get_or_create(user=request.user, actualite=a)
        a = _avec_compteurs(Actualite.objects.filter(pk=a.pk), request.user).get()
        rep = actualite_json(a, request.user, self.d, self.p, request, statistiques=True)
        rep['commentaires'] = _commentaires(a, request.user, self.d) if rep['commentaires_actifs'] or self.d['moderer'] else []
        return Response(rep)

    def patch(self, request, pk):
        a = self.actualite(pk, voir=False)
        if a.auteur_id != request.user.id:
            raise PermissionDenied("Seul l'auteur modifie sa publication.")
        if a.statut == 'masquee':
            raise ValidationError("Publication masquée par la modération : elle ne peut plus être modifiée.")
        etait = a.statut
        with transaction.atomic():
            supprimer = _liste_ids(request, 'supprimer_pieces')
            if supprimer:
                for piece in a.pieces.filter(pk__in=supprimer):
                    piece.fichier.delete(save=False)
                    piece.delete()
            agences, verifies = _appliquer(a, request, self.d, self.p, creation=False)
            publier = _booleen(request.data.get('publier'), False)
            if etait in ('brouillon', 'refusee') and publier:
                a.statut = 'publiee' if self.d['sans_validation'] else 'en_attente'
                a.motif_refus = ''
            elif etait == 'publiee' and not self.d['sans_validation']:
                a.statut = 'en_attente'          # modification d'une publication validée : à revalider
            a.save()
            if agences is not None:
                a.agences.set(agences)
            _enregistrer_pieces(a, verifies)
        if a.statut == 'publiee' and a.publie_le <= timezone.now():
            transaction.on_commit(lambda: notifier_publication(a))
        a = _avec_compteurs(Actualite.objects.filter(pk=a.pk), request.user).get()
        return Response(actualite_json(a, request.user, self.d, self.p, request, statistiques=True))

    def delete(self, request, pk):
        a = self.actualite(pk, voir=False)
        if a.auteur_id != request.user.id and not self.d['moderer']:
            raise PermissionDenied("Vous ne pouvez pas supprimer cette publication.")
        for piece in a.pieces.all():
            piece.fichier.delete(save=False)
        a.delete()
        return Response(status=status.HTTP_204_NO_CONTENT)


class JaimeView(_Base):
    """POST actualites/<id>/jaime/ (bascule) ; GET : personnes qui aiment."""

    def get(self, request, pk):
        a = self.actualite(pk)
        js = JaimeActualite.objects.filter(actualite=a, commentaire__isnull=True).select_related('user')
        return Response([auteur_json(j.user) for j in js.order_by('-created_at')[:200]])

    def post(self, request, pk):
        a = self.actualite(pk)
        if a.statut != 'publiee' or not (self.p.jaime_actifs and a.jaime_actifs):
            raise ValidationError("Les « J'aime » sont désactivés pour cette publication.")
        j = JaimeActualite.objects.filter(actualite=a, user=request.user, commentaire__isnull=True).first()
        if j:
            j.delete()
        else:
            JaimeActualite.objects.get_or_create(actualite=a, user=request.user, commentaire=None)
        return Response({'moi_jaime': j is None,
                         'nb_jaime': a.jaimes.filter(commentaire__isnull=True).count()})


class CommentairesView(_Base):
    """GET actualites/<id>/commentaires/?depuis=ISO (nouveaux / modifiés) ; POST {texte, parent}"""

    def get(self, request, pk):
        a = self.actualite(pk)
        depuis = _date(request.query_params.get('depuis'), 'depuis')
        maintenant = timezone.now()
        return Response({'maintenant': maintenant.isoformat(),
                         'commentaires': _commentaires(a, request.user, self.d, depuis),
                         'nb_commentaires': a.commentaires.filter(masque=False).count(),
                         'nb_jaime': a.jaimes.filter(commentaire__isnull=True).count(),
                         'ids': list(_ids_commentaires_visibles(a, request.user, self.d))
                         if depuis is not None else None})

    def post(self, request, pk):
        a = self.actualite(pk)
        if a.statut != 'publiee' or not (self.p.commentaires_actifs and a.commentaires_actifs):
            raise ValidationError("Les commentaires sont désactivés pour cette publication.")
        texte = str(request.data.get('texte') or '').strip()
        if not texte:
            raise ValidationError({'texte': "Le commentaire est vide."})
        parent = None
        if str(request.data.get('parent') or '').isdigit():
            parent = get_object_or_404(CommentaireActualite, pk=int(request.data['parent']), actualite=a)
            if parent.parent_id:
                parent = parent.parent          # un seul niveau de réponses
        c = CommentaireActualite.objects.create(actualite=a, auteur=request.user, parent=parent, texte=texte[:2000])
        transaction.on_commit(lambda: notifier_commentaire(c))
        return Response(commentaire_json(c, request.user, self.d, a), status=status.HTTP_201_CREATED)


class CommentaireView(_Base):
    """PATCH {texte} (auteur) / DELETE (auteur, modérateur) actualites/commentaires/<id>/"""

    def commentaire(self, pk):
        c = get_object_or_404(CommentaireActualite.objects.select_related('actualite', 'auteur'), pk=pk)
        if not peut_voir(self.request.user, c.actualite, self.d, self.p):
            raise NotFound("Commentaire introuvable.")
        return c

    def patch(self, request, pk):
        c = self.commentaire(pk)
        if c.auteur_id != request.user.id or c.masque:
            raise PermissionDenied("Vous ne pouvez pas modifier ce commentaire.")
        texte = str(request.data.get('texte') or '').strip()
        if not texte:
            raise ValidationError({'texte': "Le commentaire est vide."})
        c.texte = texte[:2000]
        c.save(update_fields=['texte', 'updated_at'])
        return Response(commentaire_json(c, request.user, self.d, c.actualite))

    def delete(self, request, pk):
        c = self.commentaire(pk)
        if c.auteur_id != request.user.id and not self.d['moderer']:
            raise PermissionDenied("Vous ne pouvez pas supprimer ce commentaire.")
        c.delete()
        return Response(status=status.HTTP_204_NO_CONTENT)


class CommentaireActionView(_Base):
    """POST actualites/commentaires/<id>/jaime|masquer|signaler/"""
    action = ''

    def post(self, request, pk):
        c = get_object_or_404(CommentaireActualite.objects.select_related('actualite'), pk=pk)
        a = c.actualite
        if not peut_voir(request.user, a, self.d, self.p):
            raise NotFound("Commentaire introuvable.")
        if self.action == 'jaime':
            if not (self.p.jaime_actifs and a.jaime_actifs):
                raise ValidationError("Les « J'aime » sont désactivés.")
            j = JaimeActualite.objects.filter(commentaire=c, user=request.user).first()
            if j:
                j.delete()
            else:
                JaimeActualite.objects.create(actualite=a, commentaire=c, user=request.user)
            return Response({'moi_jaime': j is None, 'nb_jaime': c.jaimes.count()})
        if self.action == 'masquer':
            if not (self.d['moderer'] or a.auteur_id == request.user.id):
                raise PermissionDenied("Vous ne pouvez pas masquer ce commentaire.")
            c.masque = _booleen(request.data.get('masque'), True)
            c.masque_par = request.user if c.masque else None
            c.save(update_fields=['masque', 'masque_par', 'updated_at'])
            SignalementActualite.objects.filter(commentaire=c, statut='ouvert').update(
                statut='masque' if c.masque else 'ignore', traite_par=request.user, traite_le=timezone.now())
            return Response(commentaire_json(c, request.user, self.d, a))
        return _signaler(request, a, c, self.d)


def _signaler(request, a, c, d):
    if SignalementActualite.objects.filter(user=request.user, actualite=a, commentaire=c, statut='ouvert').exists():
        return Response({'detail': "Vous avez déjà signalé ce contenu."})
    SignalementActualite.objects.create(user=request.user, actualite=a, commentaire=c,
                                        motif=str(request.data.get('motif') or '')[:255])
    mods = _moderateurs()
    transaction.on_commit(lambda: _en_fond(
        _envoyer, mods, "🚩 Contenu signalé",
        f"{'Un commentaire' if c else 'Une publication'} a été signalé : {_extrait(c.texte if c else a.texte, 70)}",
        {'ecran': 'actualites_moderation', 'actualite_id': a.id}))
    return Response({'detail': "Merci, le contenu a été signalé à la modération."}, status=status.HTTP_201_CREATED)


class SignalerView(_Base):
    """POST actualites/<id>/signaler/ {motif}"""

    def post(self, request, pk):
        return _signaler(request, self.actualite(pk), None, self.d)


class ModererView(_Base):
    """POST actualites/<id>/moderer/ {action: valider|refuser|masquer|retablir|epingler|desepingler, motif}"""

    def post(self, request, pk):
        if not self.d['moderer']:
            raise PermissionDenied("Réservé à la modération.")
        a = self.actualite(pk, voir=False)
        action = request.data.get('action')
        motif = str(request.data.get('motif') or '').strip()[:255]
        maintenant = timezone.now()
        message = None
        if action == 'valider':
            if a.statut != 'en_attente':
                raise ValidationError("Cette publication n'est pas en attente.")
            a.statut = 'publiee'
            message = ("✅ Publication validée", "Votre publication est en ligne.")
        elif action == 'refuser':
            if a.statut != 'en_attente':
                raise ValidationError("Cette publication n'est pas en attente.")
            if not motif:
                raise ValidationError({'motif': "Indiquez le motif du refus."})
            a.statut, a.motif_refus = 'refusee', motif
            message = ("❌ Publication refusée", f"Motif : {motif}")
        elif action == 'masquer':
            a.statut, a.motif_refus, a.epinglee = 'masquee', motif, False
            message = ("🙈 Publication masquée", f"Votre publication a été masquée par la modération"
                       + (f" : {motif}" if motif else '.'))
            SignalementActualite.objects.filter(actualite=a, commentaire__isnull=True, statut='ouvert').update(
                statut='masque', traite_par=request.user, traite_le=maintenant)
        elif action == 'retablir':
            if a.statut != 'masquee':
                raise ValidationError("Cette publication n'est pas masquée.")
            a.statut, a.motif_refus = 'publiee', ''
        elif action in ('epingler', 'desepingler'):
            if a.statut != 'publiee':
                raise ValidationError("Seule une publication en ligne peut être épinglée.")
            a.epinglee = action == 'epingler'
        else:
            raise ValidationError({'action': "Action inconnue."})
        a.modere_par, a.modere_le = request.user, maintenant
        a.save()
        if message and a.auteur_id != request.user.id:
            auteur = [a.auteur]
            transaction.on_commit(lambda: _en_fond(_envoyer, auteur, message[0], message[1],
                                                   {'ecran': 'actualites', 'actualite_id': a.id}))
        if a.statut == 'publiee' and a.publie_le <= maintenant:
            transaction.on_commit(lambda: notifier_publication(a))
        a = _avec_compteurs(Actualite.objects.filter(pk=a.pk), request.user).get()
        return Response(actualite_json(a, request.user, self.d, self.p, request))


class ModerationView(_Base):
    """GET actualites/moderation/ : à valider, signalements ouverts, masquées."""

    def get(self, request):
        if not self.d['moderer']:
            raise PermissionDenied("Réservé à la modération.")
        attente = _avec_compteurs(Actualite.objects.filter(statut='en_attente').order_by('created_at'), request.user)
        masquees = _avec_compteurs(Actualite.objects.filter(statut='masquee').order_by('-modere_le'), request.user)[:50]
        signalements = (SignalementActualite.objects.filter(statut='ouvert')
                        .select_related('user', 'actualite__auteur', 'commentaire__auteur'))
        groupes = {}
        for s in signalements:
            cle = ('c', s.commentaire_id) if s.commentaire_id else ('a', s.actualite_id)
            g = groupes.setdefault(cle, {
                'type': 'commentaire' if s.commentaire_id else 'publication',
                'actualite_id': s.actualite_id, 'commentaire_id': s.commentaire_id,
                'auteur': auteur_json(s.commentaire.auteur if s.commentaire_id else s.actualite.auteur),
                'texte': _extrait(s.commentaire.texte if s.commentaire_id else s.actualite.texte, 200),
                'nb': 0, 'motifs': [], 'ids': [], 'dernier': s.created_at.isoformat()})
            g['nb'] += 1
            g['ids'].append(s.id)
            if s.motif:
                g['motifs'].append(s.motif)
        return Response({
            'a_valider': [actualite_json(a, request.user, self.d, self.p, request) for a in attente],
            'signalements': sorted(groupes.values(), key=lambda g: g['dernier'], reverse=True),
            'masquees': [actualite_json(a, request.user, self.d, self.p, request) for a in masquees],
        })


class SignalementsTraiterView(_Base):
    """POST actualites/signalements/traiter/ {ids, action: masquer|ignorer}"""

    def post(self, request):
        if not self.d['moderer']:
            raise PermissionDenied("Réservé à la modération.")
        ids = _liste_ids(request, 'ids')
        action = request.data.get('action')
        if action not in ('masquer', 'ignorer'):
            raise ValidationError({'action': "masquer ou ignorer."})
        sigs = list(SignalementActualite.objects.filter(pk__in=ids, statut='ouvert').select_related('actualite', 'commentaire'))
        maintenant = timezone.now()
        for s in sigs:
            if action == 'masquer':
                if s.commentaire_id:
                    CommentaireActualite.objects.filter(pk=s.commentaire_id).update(masque=True, masque_par=request.user)
                else:
                    Actualite.objects.filter(pk=s.actualite_id).update(statut='masquee', epinglee=False,
                                                                       modere_par=request.user, modere_le=maintenant)
            s.statut, s.traite_par, s.traite_le = ('masque' if action == 'masquer' else 'ignore'), request.user, maintenant
            s.save(update_fields=['statut', 'traite_par', 'traite_le'])
        return Response({'traites': len(sigs)})


class NouveautesView(_Base):
    """
    GET actualites/nouveautes/?depuis=ISO&ids=1,2,3 : actualisation automatique du fil.
    Nouvelles publications depuis « depuis » et compteurs à jour des publications affichées.
    """

    def get(self, request):
        maintenant = timezone.now()
        depuis = _date(request.query_params.get('depuis'), 'depuis') or maintenant
        ids = [int(i) for i in (request.query_params.get('ids') or '').split(',') if i.strip().isdigit()][:100]
        qs = visibles(request.user, self.p, self.d) if self.p.actif else Actualite.objects.none()
        nouvelles = qs.filter(publie_le__gt=depuis).exclude(auteur=request.user).count()
        maj = []
        if ids:
            for a in _avec_compteurs(qs.filter(pk__in=ids), request.user):
                maj.append({'id': a.id, 'nb_jaime': a.nb_jaime, 'nb_commentaires': a.nb_commentaires,
                            'moi_jaime': bool(a.moi_jaime), 'epinglee': a.epinglee})
            presents = {m['id'] for m in maj}
            retirees = [i for i in ids if i not in presents]
        else:
            retirees = []
        return Response({'maintenant': maintenant.isoformat(), 'nouvelles': nouvelles, 'maj': maj,
                         'retirees': retirees})


class VuesView(_Base):
    """POST actualites/vues/ {ids} : publications affichées (statistiques de l'auteur)."""

    def post(self, request):
        ids = _liste_ids(request, 'ids')[:50]
        for a in visibles(request.user, self.p, self.d).filter(pk__in=ids).exclude(auteur=request.user):
            VueActualite.objects.get_or_create(user=request.user, actualite=a)
        return Response({'ok': True})


class DroitsView(_Base):
    """GET actualites/droits/ : droits, réglages utiles à l'écran, catégories, agences."""

    def get(self, request):
        p = self.p
        agences = Agence.objects.order_by('nom_agence')
        if not self.d['moderer'] and ROLE_GESTIONNAIRE in get_roles(request.user) and not is_admin(request.user):
            agences = agences.filter(pk__in=agences_gerees(request.user) or set())
        return Response({
            **self.d,
            'reglages': {'jaime_actifs': p.jaime_actifs, 'commentaires_actifs': p.commentaires_actifs,
                         'restriction_agences': p.restriction_agences, 'videos_hebergees': p.videos_hebergees,
                         'liens_video': p.liens_video, 'video_max_mo': p.video_max_mo,
                         'video_max_secondes': p.video_max_secondes, 'document_max_mo': p.document_max_mo,
                         'image_max_mo': IMAGE_MAX_MO, 'max_images': MAX_IMAGES, 'max_documents': MAX_DOCUMENTS},
            'categories': [{'id': c.id, 'libelle': c.libelle} for c in CategorieActualite.objects.filter(actif=True)],
            'agences': [{'id': a.id, 'nom': a.nom_agence} for a in agences],
            'a_moderer': (Actualite.objects.filter(statut='en_attente').count()
                          + SignalementActualite.objects.filter(statut='ouvert').values('actualite', 'commentaire')
                          .distinct().count()) if self.d['moderer'] else 0,
        })


class ParametresView(APIView):
    """
    GET / PATCH actualites/parametres/ (administrateurs) : réglages, droits par rôle,
    catégories [{id?, libelle, actif, ordre}], exceptions par personne.
    """
    permission_classes = [IsAuthenticated]
    CHAMPS = ('actif', 'jaime_actifs', 'commentaires_actifs', 'restriction_agences', 'videos_hebergees',
              'liens_video', 'notifier_publication')
    NOMBRES = {'video_max_mo': (1, 200), 'video_max_secondes': (10, 1800), 'document_max_mo': (1, 50)}
    ROLES = ('admin', 'communication', 'gestionnaire', 'employe')

    def _exiger(self, request):
        if not is_admin(request.user):
            raise PermissionDenied("Réservé aux administrateurs.")

    def _reponse(self):
        p = ParametresActualites.charger()
        return Response({
            **{c: getattr(p, c) for c in self.CHAMPS}, **{n: getattr(p, n) for n in self.NOMBRES},
            'droits': {r: {**{'publier': False, 'sans_validation': False, 'moderer': False}, **(p.droits or {}).get(r, {})}
                       for r in self.ROLES},
            'libelles_roles': {'admin': 'Administrateur', 'communication': 'Communication / RH',
                               'gestionnaire': 'Gestionnaire', 'employe': 'Employé'},
            'categories': [{'id': c.id, 'libelle': c.libelle, 'actif': c.actif, 'ordre': c.ordre,
                            'nb': c.actualites.count()} for c in CategorieActualite.objects.all()],
            'exceptions': [{'id': e.id, 'user_id': e.user_id, 'nom': nom_complet(e.user), 'matricule': e.user.username,
                            'role': role_affiche(e.user), 'publier': e.publier, 'sans_validation': e.sans_validation}
                           for e in DroitActualite.objects.select_related('user').order_by('user__nom')],
        })

    def get(self, request):
        self._exiger(request)
        return self._reponse()

    def patch(self, request):
        self._exiger(request)
        p = ParametresActualites.charger()
        data = request.data
        for c in self.CHAMPS:
            if c in data:
                setattr(p, c, _booleen(data.get(c), getattr(p, c)))
        for n, (mini, maxi) in self.NOMBRES.items():
            if n in data:
                try:
                    v = int(data.get(n))
                except (TypeError, ValueError):
                    raise ValidationError({n: "Nombre attendu."})
                if not mini <= v <= maxi:
                    raise ValidationError({n: f"Entre {mini} et {maxi}."})
                setattr(p, n, v)
        if isinstance(data.get('droits'), dict):
            droits_ = dict(p.droits or {})
            for r in self.ROLES:
                v = data['droits'].get(r)
                if isinstance(v, dict):
                    droits_[r] = {k: bool(v.get(k, droits_.get(r, {}).get(k, False)))
                                  for k in ('publier', 'sans_validation', 'moderer')}
            droits_['admin'] = {'publier': True, 'sans_validation': True, 'moderer': True}   # jamais bloqué
            p.droits = droits_
        with transaction.atomic():
            p.save()
            if isinstance(data.get('categories'), list):
                gardes = []
                for i, c in enumerate(data['categories']):
                    libelle = str(c.get('libelle') or '').strip()[:60]
                    if not libelle:
                        continue
                    if str(c.get('id') or '').isdigit():
                        obj = CategorieActualite.objects.filter(pk=int(c['id'])).first()
                        if obj is None:
                            continue
                        obj.libelle, obj.actif, obj.ordre = libelle, _booleen(c.get('actif'), True), i
                        obj.save()
                    else:
                        obj, _ = CategorieActualite.objects.get_or_create(libelle=libelle, defaults={'ordre': i})
                    gardes.append(obj.id)
                # Catégorie retirée : supprimée si jamais utilisée, sinon désactivée
                for c in CategorieActualite.objects.exclude(pk__in=gardes):
                    if c.actualites.exists():
                        c.actif = False
                        c.save(update_fields=['actif'])
                    else:
                        c.delete()
        return self._reponse()


class ExceptionsView(APIView):
    """POST actualites/exceptions/ {user, publier, sans_validation} ; DELETE actualites/exceptions/<id>/"""
    permission_classes = [IsAuthenticated]

    def post(self, request):
        if not is_admin(request.user):
            raise PermissionDenied("Réservé aux administrateurs.")
        u = get_object_or_404(User, pk=request.data.get('user'))
        if is_compte_prestataire(u):
            raise ValidationError({'user': "Les comptes prestataires n'ont pas accès aux actualités."})
        e, _ = DroitActualite.objects.update_or_create(user=u, defaults={
            'publier': _booleen(request.data.get('publier'), True),
            'sans_validation': _booleen(request.data.get('sans_validation'), False),
            'cree_par': request.user})
        return Response({'id': e.id}, status=status.HTTP_201_CREATED)

    def delete(self, request, pk):
        if not is_admin(request.user):
            raise PermissionDenied("Réservé aux administrateurs.")
        DroitActualite.objects.filter(pk=pk).delete()
        return Response(status=status.HTTP_204_NO_CONTENT)
