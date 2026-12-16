// Une publication du fil : texte, images, vidéo, documents, J'aime,
// commentaires (réponses, J'aime, modification, masquage, signalement).
// Commentaires ouverts : actualisés automatiquement toutes les 8 s.
import { Component, DestroyRef, EventEmitter, Input, OnDestroy, Output, inject } from '@angular/core';
import { CommonModule } from '@angular/common';
import { FormsModule } from '@angular/forms';
import { DomSanitizer, SafeResourceUrl } from '@angular/platform-browser';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { ToastrService } from 'ngx-toastr';
import { BsDropdownModule } from 'ngx-bootstrap/dropdown';
import {
  Actualite, ActualitesService, AuteurActu, CommentaireActu, ilYA, tailleFichier,
} from 'src/app/core/services/actualites/actualites.service';
import { couleurAuteur, messageErreur, texteRiche } from './actualites-outils';

const ACTUALISATION_COMMENTAIRES_MS = 8000;

@Component({
  selector: 'app-carte-actualite',
  standalone: true,
  imports: [CommonModule, FormsModule, BsDropdownModule],
  templateUrl: './carte-actualite.component.html',
})
export class CarteActualiteComponent implements OnDestroy {
  private api = inject(ActualitesService);
  private toastr = inject(ToastrService);
  private sanitizer = inject(DomSanitizer);
  private destroyRef = inject(DestroyRef);

  @Input({ required: true }) a!: Actualite;
  /** Ouvrir les commentaires dès l'affichage (lien d'une notification) */
  @Input() set ouvrir(v: boolean) { if (v && !this.ouverts) this.basculerCommentaires(); }
  @Output() modifier = new EventEmitter<Actualite>();
  @Output() supprimee = new EventEmitter<number>();
  @Output() changee = new EventEmitter<Actualite>();

  readonly ilYA = ilYA;
  readonly taille = tailleFichier;
  readonly couleur = couleurAuteur;
  readonly riche = texteRiche;

  ouverts = false;
  commentaires: CommentaireActu[] = [];
  chargementCom = false;
  nouveau = '';
  reponseA: CommentaireActu | null = null;
  reponse = '';
  enEdition: number | null = null;
  texteEdition = '';
  envoi = false;
  texteComplet = false;
  imageOuverte: number | null = null;
  videoLancee = false;
  /** Liens des fichiers : signés, valables 2 heures (renouvelés avant expiration ou si refusés) */
  private liensObtenus = Date.now();
  private renouvellement = false;
  aimeurs: AuteurActu[] | null = null;
  private depuis = '';
  private minuterie: any = null;

  ngOnDestroy(): void { this.arreter(); }

  get texteLong(): boolean { return (this.a.texte || '').length > 420; }
  get texteAffiche(): string {
    return this.texteLong && !this.texteComplet ? this.a.texte.slice(0, 400) + '…' : this.a.texte;
  }
  get embed(): SafeResourceUrl | null {
    const e = this.a.video_embed?.embed;
    return e ? this.sanitizer.bypassSecurityTrustResourceUrl(e + (e.includes('?') ? '&' : '?') + 'autoplay=1') : null;
  }
  get publicTexte(): string { return this.a.agences.length ? this.a.agences.map(x => x.nom).join(', ') : 'Toutes les agences'; }
  racines(): CommentaireActu[] { return this.commentaires.filter(c => !c.parent_id); }
  reponses(c: CommentaireActu): CommentaireActu[] { return this.commentaires.filter(x => x.parent_id === c.id); }

  // ── J'aime ─────────────────────────────────────────────────
  aimer(): void {
    if (!this.a.jaime_actifs || this.a.statut !== 'publiee') return;
    const avant = { m: this.a.moi_jaime, n: this.a.nb_jaime };
    this.a.moi_jaime = !avant.m;                                   // réponse immédiate à l'écran
    this.a.nb_jaime = avant.n + (avant.m ? -1 : 1);
    this.api.jaime(this.a.id).pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: r => { this.a.moi_jaime = r.moi_jaime; this.a.nb_jaime = r.nb_jaime; this.aimeurs = null; },
      error: e => { this.a.moi_jaime = avant.m; this.a.nb_jaime = avant.n; this.toastr.error(messageErreur(e, "J'aime impossible.")); },
    });
  }

  voirAimeurs(): void {
    if (this.aimeurs) { this.aimeurs = null; return; }
    this.api.quiAime(this.a.id).pipe(takeUntilDestroyed(this.destroyRef)).subscribe(l => this.aimeurs = l);
  }

  // ── Commentaires (actualisés automatiquement) ──────────────
  basculerCommentaires(): void {
    this.ouverts = !this.ouverts;
    if (!this.ouverts) { this.arreter(); return; }
    this.chargementCom = true;
    this.api.commentaires(this.a.id).pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: r => {
        this.commentaires = r.commentaires; this.depuis = r.maintenant; this.chargementCom = false;
        this.a.nb_commentaires = r.nb_commentaires;
        this.minuterie = setInterval(() => this.actualiser(), ACTUALISATION_COMMENTAIRES_MS);
      },
      error: () => this.chargementCom = false,
    });
  }

  private arreter(): void { if (this.minuterie) { clearInterval(this.minuterie); this.minuterie = null; } }

  /** Nouveaux commentaires, modifiés et supprimés depuis la dernière lecture (sans recharger la page) */
  private actualiser(): void {
    if (document.hidden || !this.depuis) return;
    this.api.commentaires(this.a.id, this.depuis).pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: r => {
        this.depuis = r.maintenant;
        for (const c of r.commentaires) {
          const i = this.commentaires.findIndex(x => x.id === c.id);
          if (i >= 0) this.commentaires[i] = { ...c, moi_jaime: this.commentaires[i].moi_jaime || c.moi_jaime };
          else this.commentaires.push(c);
        }
        if (r.ids) {
          const presents = new Set(r.ids);
          this.commentaires = this.commentaires.filter(c => presents.has(c.id) || c.masque);
        }
        this.a.nb_commentaires = r.nb_commentaires;
        this.a.nb_jaime = r.nb_jaime;
      },
      error: () => {},
    });
  }

  envoyer(parent: CommentaireActu | null = null): void {
    const texte = (parent ? this.reponse : this.nouveau).trim();
    if (!texte || this.envoi) return;
    this.envoi = true;
    this.api.commenter(this.a.id, texte, parent?.id).pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: c => {
        this.envoi = false;
        if (!this.commentaires.some(x => x.id === c.id)) this.commentaires.push(c);
        this.a.nb_commentaires++;
        if (parent) { this.reponse = ''; this.reponseA = null; } else this.nouveau = '';
      },
      error: e => { this.envoi = false; this.toastr.error(messageErreur(e, 'Commentaire non envoyé.')); },
    });
  }

  aimerCommentaire(c: CommentaireActu): void {
    if (!this.a.jaime_actifs) return;
    this.api.jaimeCommentaire(c.id).pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: r => { c.moi_jaime = r.moi_jaime; c.nb_jaime = r.nb_jaime; },
      error: e => this.toastr.error(messageErreur(e, "J'aime impossible.")),
    });
  }

  editer(c: CommentaireActu): void { this.enEdition = c.id; this.texteEdition = c.texte; }

  enregistrerEdition(c: CommentaireActu): void {
    const t = this.texteEdition.trim();
    if (!t) return;
    this.api.modifierCommentaire(c.id, t).pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: r => { Object.assign(c, r); this.enEdition = null; },
      error: e => this.toastr.error(messageErreur(e, 'Modification impossible.')),
    });
  }

  supprimerCommentaire(c: CommentaireActu): void {
    if (!confirm('Supprimer ce commentaire ?')) return;
    this.api.supprimerCommentaire(c.id).pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: () => {
        const avant = this.commentaires.length;
        this.commentaires = this.commentaires.filter(x => x.id !== c.id && x.parent_id !== c.id);
        this.a.nb_commentaires = Math.max(0, this.a.nb_commentaires - (avant - this.commentaires.length));
      },
      error: e => this.toastr.error(messageErreur(e, 'Suppression impossible.')),
    });
  }

  masquerCommentaire(c: CommentaireActu): void {
    this.api.masquerCommentaire(c.id, !c.masque).pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: r => { Object.assign(c, r); this.a.nb_commentaires += r.masque ? -1 : 1; },
      error: e => this.toastr.error(messageErreur(e, 'Action impossible.')),
    });
  }

  signaler(c?: CommentaireActu): void {
    const motif = prompt(c ? 'Pourquoi signalez-vous ce commentaire ?' : 'Pourquoi signalez-vous cette publication ?');
    if (motif === null) return;
    this.api.signaler(this.a.id, motif, c?.id).pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: r => this.toastr.success(r.detail),
      error: e => this.toastr.error(messageErreur(e, 'Signalement impossible.')),
    });
  }

  // ── Publication ────────────────────────────────────────────
  supprimer(): void {
    if (!confirm('Supprimer définitivement cette publication, ses commentaires et ses fichiers ?')) return;
    this.api.supprimer(this.a.id).pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: () => { this.toastr.success('Publication supprimée.'); this.supprimee.emit(this.a.id); },
      error: e => this.toastr.error(messageErreur(e, 'Suppression impossible.')),
    });
  }

  moderer(action: 'epingler' | 'desepingler' | 'masquer'): void {
    let motif = '';
    if (action === 'masquer') {
      const m = prompt("Motif du masquage (communiqué à l'auteur) :");
      if (m === null) return;
      motif = m;
    }
    this.api.moderer(this.a.id, action, motif).pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: r => {
        Object.assign(this.a, r);
        this.changee.emit(this.a);
        this.toastr.success(action === 'masquer' ? 'Publication masquée.' : action === 'epingler' ? 'Publication épinglée.' : 'Publication désépinglée.');
      },
      error: e => this.toastr.error(messageErreur(e, 'Action impossible.')),
    });
  }

  iconeDocument(nom: string): string {
    const ext = (nom.split('.').pop() || '').toLowerCase();
    if (ext === 'pdf') return 'ri-file-pdf-line ac-pdf';
    if (['xls', 'xlsx', 'csv'].includes(ext)) return 'ri-file-excel-2-line ac-xls';
    if (['doc', 'docx'].includes(ext)) return 'ri-file-word-2-line ac-doc';
    if (['ppt', 'pptx'].includes(ext)) return 'ri-file-ppt-2-line ac-ppt';
    return 'ri-file-line';
  }

  telecharger(url: string): string { return url + '&telecharger=1'; }

  // ── Liens des fichiers (2 heures) ───────────────────────────
  private get liensAnciens(): boolean { return Date.now() - this.liensObtenus > 100 * 60_000; }

  /** Image ou vidéo refusée (lien expiré, page ouverte depuis longtemps) : liens renouvelés une fois. */
  renouvelerLiens(apres?: () => void): void {
    if (this.renouvellement) return;
    this.renouvellement = true;
    this.api.detail(this.a.id).pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: d => {
        this.a.images = d.images; this.a.video = d.video; this.a.documents = d.documents;
        this.liensObtenus = Date.now();
        this.renouvellement = false;
        apres?.();
      },
      error: () => { this.renouvellement = false; },
    });
  }

  erreurFichier(): void {
    if (this.liensAnciens) this.renouvelerLiens();
  }

  /** Document : lien renouvelé juste avant l'ouverture s'il approche de l'expiration. */
  ouvrirDocument(ev: Event, id: number, telecharger: boolean): void {
    if (!this.liensAnciens) return;
    ev.preventDefault();
    const fenetre = telecharger ? null : window.open('', '_blank');
    this.renouvelerLiens(() => {
      const d = this.a.documents.find(x => x.id === id);
      if (!d) { fenetre?.close(); return; }
      const url = telecharger ? this.telecharger(d.url) : d.url;
      if (fenetre) fenetre.location.href = url; else window.location.href = url;
    });
  }
}
