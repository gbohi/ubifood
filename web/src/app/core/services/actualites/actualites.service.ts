// Actualités : fil, publication, J'aime, commentaires, modération, réglages.
// API : api/actualites.py. L'actualisation automatique interroge
// actualites/nouveautes/ et actualites/<id>/commentaires/?depuis=.
import { Injectable, inject } from '@angular/core';
import { HttpClient, HttpParams } from '@angular/common/http';
import { Observable } from 'rxjs';
import { environment } from 'src/environments/environment';

export interface AuteurActu { id: number; nom: string; initiales: string; role: string; photo_url: string | null }
export interface FichierActu { id: number; nom: string; taille?: number; url: string }
export interface Actualite {
  id: number; auteur: AuteurActu; texte: string;
  categorie: { id: number; libelle: string } | null; agences: { id: number; nom: string }[];
  statut: 'brouillon' | 'en_attente' | 'publiee' | 'refusee' | 'masquee'; statut_libelle: string;
  publie_le: string; retirer_le: string | null; programmee: boolean; epinglee: boolean;
  jaime_actifs: boolean; commentaires_actifs: boolean;
  jaime_actifs_publication: boolean; commentaires_actifs_publication: boolean;
  nb_jaime: number; nb_commentaires: number; moi_jaime: boolean;
  images: FichierActu[]; video: FichierActu | null; video_lien: string | null;
  video_embed: { source: string; id: string | null; embed: string | null; miniature: string | null } | null;
  documents: FichierActu[];
  est_auteur: boolean; peut_modifier: boolean; peut_supprimer: boolean; peut_moderer: boolean;
  motif_refus: string; notifier: boolean;
  statistiques?: { vues: number; telechargements: number };
  commentaires?: CommentaireActu[];
}
export interface CommentaireActu {
  id: number; actualite_id: number; parent_id: number | null; auteur: AuteurActu; texte: string; masque: boolean;
  created_at: string; modifie: boolean; nb_jaime: number; moi_jaime: boolean;
  peut_modifier: boolean; peut_supprimer: boolean; peut_masquer: boolean;
}
export interface DroitsActu {
  acces: boolean; actif: boolean; publier: boolean; sans_validation: boolean; moderer: boolean; epingler: boolean;
  administrer: boolean; a_moderer: number;
  reglages: { jaime_actifs: boolean; commentaires_actifs: boolean; restriction_agences: boolean; videos_hebergees: boolean;
              liens_video: boolean; video_max_mo: number; video_max_secondes: number; document_max_mo: number;
              image_max_mo: number; max_images: number; max_documents: number };
  categories: { id: number; libelle: string }[];
  agences: { id: number; nom: string }[];
}
export interface PageActus { resultats: Actualite[]; total: number; page: number; nb_pages: number; maintenant: string }
export interface Nouveautes {
  maintenant: string; nouvelles: number; retirees: number[];
  maj: { id: number; nb_jaime: number; nb_commentaires: number; moi_jaime: boolean; epinglee: boolean }[];
}
export interface ModerationActus {
  a_valider: Actualite[]; masquees: Actualite[];
  signalements: { type: 'publication' | 'commentaire'; actualite_id: number; commentaire_id: number | null; auteur: AuteurActu;
                  texte: string; nb: number; motifs: string[]; ids: number[]; dernier: string }[];
}
export interface ParametresActus {
  actif: boolean; jaime_actifs: boolean; commentaires_actifs: boolean; restriction_agences: boolean;
  videos_hebergees: boolean; liens_video: boolean; notifier_publication: boolean;
  video_max_mo: number; video_max_secondes: number; document_max_mo: number;
  droits: Record<string, { publier: boolean; sans_validation: boolean; moderer: boolean }>;
  libelles_roles: Record<string, string>;
  categories: { id?: number; libelle: string; actif: boolean; ordre?: number; nb?: number }[];
  exceptions: { id: number; user_id: number; nom: string; matricule: string; role: string; publier: boolean; sans_validation: boolean }[];
}

function params(v: Record<string, any>): HttpParams {
  let p = new HttpParams();
  for (const [k, x] of Object.entries(v)) if (x !== null && x !== undefined && x !== '') p = p.set(k, String(x));
  return p;
}

@Injectable({ providedIn: 'root' })
export class ActualitesService {
  private http = inject(HttpClient);
  private url = `${environment.apiUrl}/api/api/actualites`;

  droits(): Observable<DroitsActu> { return this.http.get<DroitsActu>(`${this.url}/droits/`); }
  fil(f: { categorie?: any; agence?: any; q?: string; mes?: number; page?: number; page_size?: number }): Observable<PageActus> {
    return this.http.get<PageActus>(`${this.url}/`, { params: params(f) });
  }
  detail(id: number): Observable<Actualite> { return this.http.get<Actualite>(`${this.url}/${id}/`); }
  publier(donnees: FormData): Observable<Actualite> { return this.http.post<Actualite>(`${this.url}/`, donnees); }
  modifier(id: number, donnees: FormData): Observable<Actualite> { return this.http.patch<Actualite>(`${this.url}/${id}/`, donnees); }
  supprimer(id: number): Observable<void> { return this.http.delete<void>(`${this.url}/${id}/`); }
  jaime(id: number): Observable<{ moi_jaime: boolean; nb_jaime: number }> { return this.http.post<any>(`${this.url}/${id}/jaime/`, {}); }
  quiAime(id: number): Observable<AuteurActu[]> { return this.http.get<AuteurActu[]>(`${this.url}/${id}/jaime/`); }
  commentaires(id: number, depuis?: string): Observable<{ maintenant: string; commentaires: CommentaireActu[]; nb_commentaires: number; nb_jaime: number; ids: number[] | null }> {
    return this.http.get<any>(`${this.url}/${id}/commentaires/`, { params: params({ depuis }) });
  }
  commenter(id: number, texte: string, parent?: number | null): Observable<CommentaireActu> {
    return this.http.post<CommentaireActu>(`${this.url}/${id}/commentaires/`, { texte, parent: parent ?? null });
  }
  modifierCommentaire(id: number, texte: string): Observable<CommentaireActu> { return this.http.patch<CommentaireActu>(`${this.url}/commentaires/${id}/`, { texte }); }
  supprimerCommentaire(id: number): Observable<void> { return this.http.delete<void>(`${this.url}/commentaires/${id}/`); }
  jaimeCommentaire(id: number): Observable<{ moi_jaime: boolean; nb_jaime: number }> { return this.http.post<any>(`${this.url}/commentaires/${id}/jaime/`, {}); }
  masquerCommentaire(id: number, masque: boolean): Observable<CommentaireActu> { return this.http.post<CommentaireActu>(`${this.url}/commentaires/${id}/masquer/`, { masque }); }
  signaler(id: number, motif: string, commentaire?: number): Observable<{ detail: string }> {
    return commentaire ? this.http.post<any>(`${this.url}/commentaires/${commentaire}/signaler/`, { motif })
      : this.http.post<any>(`${this.url}/${id}/signaler/`, { motif });
  }
  moderer(id: number, action: string, motif = ''): Observable<Actualite> { return this.http.post<Actualite>(`${this.url}/${id}/moderer/`, { action, motif }); }
  moderation(): Observable<ModerationActus> { return this.http.get<ModerationActus>(`${this.url}/moderation/`); }
  traiterSignalements(ids: number[], action: 'masquer' | 'ignorer'): Observable<any> { return this.http.post(`${this.url}/signalements/traiter/`, { ids, action }); }
  nouveautes(depuis: string, ids: number[]): Observable<Nouveautes> {
    return this.http.get<Nouveautes>(`${this.url}/nouveautes/`, { params: params({ depuis, ids: ids.join(',') }) });
  }
  vues(ids: number[]): Observable<any> { return this.http.post(`${this.url}/vues/`, { ids }); }
  parametres(): Observable<ParametresActus> { return this.http.get<ParametresActus>(`${this.url}/parametres/`); }
  enregistrerParametres(p: Partial<ParametresActus>): Observable<ParametresActus> { return this.http.patch<ParametresActus>(`${this.url}/parametres/`, p); }
  ajouterException(user: number, publier: boolean, sans_validation: boolean): Observable<any> {
    return this.http.post(`${this.url}/exceptions/`, { user, publier, sans_validation });
  }
  supprimerException(id: number): Observable<void> { return this.http.delete<void>(`${this.url}/exceptions/${id}/`); }
}

/** « il y a 5 min », « hier », « 12/12 à 08:30 » */
export function ilYA(iso: string): string {
  const d = new Date(iso);
  const s = (Date.now() - d.getTime()) / 1000;
  if (s < 0) return `le ${d.toLocaleDateString('fr-FR')} à ${d.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' })}`;
  if (s < 60) return "à l'instant";
  if (s < 3600) return `il y a ${Math.floor(s / 60)} min`;
  if (s < 86400) return `il y a ${Math.floor(s / 3600)} h`;
  if (s < 172800) return 'hier';
  if (s < 7 * 86400) return `il y a ${Math.floor(s / 86400)} jours`;
  return d.toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit', year: 'numeric' });
}

export function tailleFichier(o?: number): string {
  if (!o) return '';
  return o >= 1048576 ? `${(o / 1048576).toLocaleString('fr-FR', { maximumFractionDigits: 1 })} Mo` : `${Math.max(1, Math.round(o / 1024))} Ko`;
}
