// Fenêtre « Nouvelle publication » / « Modifier la publication » : texte,
// images, vidéo (fichier ou lien YouTube / Vimeo), documents, catégorie,
// public (agences), programmation, options. Contrôles avant envoi (type,
// taille, durée de la vidéo) ; le serveur refait les mêmes contrôles.
import { Component, DestroyRef, EventEmitter, Input, OnInit, Output, inject } from '@angular/core';
import { CommonModule } from '@angular/common';
import { FormsModule } from '@angular/forms';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { Actualite, ActualitesService, DroitsActu, tailleFichier } from 'src/app/core/services/actualites/actualites.service';
import { messageErreur } from './actualites-outils';

interface Ajout { fichier: File; type: 'image' | 'video' | 'document'; apercu?: string }

const IMAGES = ['jpg', 'jpeg', 'png', 'gif', 'webp'];
const VIDEOS = ['mp4', 'm4v', 'mov'];
const DOCUMENTS = ['pdf', 'doc', 'docx', 'xls', 'xlsx', 'csv', 'ppt', 'pptx'];

function local(iso: string | null): string {
  if (!iso) return '';
  const d = new Date(iso);
  const p = (n: number) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}T${p(d.getHours())}:${p(d.getMinutes())}`;
}

@Component({
  selector: 'app-editeur-actualite',
  standalone: true,
  imports: [CommonModule, FormsModule],
  templateUrl: './editeur-actualite.component.html',
})
export class EditeurActualiteComponent implements OnInit {
  private api = inject(ActualitesService);
  private destroyRef = inject(DestroyRef);

  @Input({ required: true }) droits!: DroitsActu;
  /** Publication à modifier ; null : nouvelle publication */
  @Input() actualite: Actualite | null = null;
  @Output() fermer = new EventEmitter<void>();
  @Output() enregistree = new EventEmitter<Actualite>();

  texte = '';
  categorie: number | '' = '';
  toutes = true;
  agences = new Set<number>();
  videoLien = '';
  programmer = false;
  publieLe = '';
  retirerLe = '';
  jaime = true;
  commentaires = true;
  epingler = false;
  notifier = true;
  ajouts: Ajout[] = [];
  aSupprimer = new Set<number>();
  erreur: string | null = null;
  envoi = false;
  readonly taille = tailleFichier;

  get r() { return this.droits.reglages; }
  get existantes() {
    const a = this.actualite;
    if (!a) return [];
    return [...a.images.map(x => ({ ...x, type: 'image' })), ...(a.video ? [{ ...a.video, type: 'video' }] : []),
            ...a.documents.map(x => ({ ...x, type: 'document' }))].filter(x => !this.aSupprimer.has(x.id));
  }
  get avecValidation(): boolean { return !this.droits.sans_validation; }

  ngOnInit(): void {
    const a = this.actualite;
    if (!a) return;
    this.texte = a.texte;
    this.categorie = a.categorie?.id ?? '';
    this.toutes = !a.agences.length;
    this.agences = new Set(a.agences.map(x => x.id));
    this.videoLien = a.video_lien || '';
    this.programmer = a.programmee;
    this.publieLe = a.programmee ? local(a.publie_le) : '';
    this.retirerLe = local(a.retirer_le);
    this.jaime = a.jaime_actifs_publication;
    this.commentaires = a.commentaires_actifs_publication;
    this.epingler = a.epinglee;
    this.notifier = a.notifier;
  }

  basculerAgence(id: number): void { this.agences.has(id) ? this.agences.delete(id) : this.agences.add(id); }

  private compte(type: string): number {
    return this.ajouts.filter(x => x.type === type).length + this.existantes.filter(x => x.type === type).length;
  }

  async choisir(e: Event): Promise<void> {
    const champ = e.target as HTMLInputElement;
    const fichiers = Array.from(champ.files || []);
    champ.value = '';
    this.erreur = null;
    for (const f of fichiers) {
      const ext = (f.name.split('.').pop() || '').toLowerCase();
      const mo = f.size / 1048576;
      const type = IMAGES.includes(ext) ? 'image' : VIDEOS.includes(ext) ? 'video' : DOCUMENTS.includes(ext) ? 'document' : null;
      if (!type) { this.erreur = `« ${f.name} » : type non autorisé (images, vidéo MP4, PDF, Word, Excel, PowerPoint).`; continue; }
      if (type === 'image' && (mo > this.r.image_max_mo || this.compte('image') >= this.r.max_images)) {
        this.erreur = mo > this.r.image_max_mo ? `« ${f.name} » : ${this.r.image_max_mo} Mo au plus par image.` : `${this.r.max_images} images au plus.`; continue;
      }
      if (type === 'document' && (mo > this.r.document_max_mo || this.compte('document') >= this.r.max_documents)) {
        this.erreur = mo > this.r.document_max_mo ? `« ${f.name} » : ${this.r.document_max_mo} Mo au plus par document.` : `${this.r.max_documents} documents au plus.`; continue;
      }
      if (type === 'video') {
        if (!this.r.videos_hebergees) { this.erreur = 'Les vidéos hébergées sont désactivées : utilisez un lien YouTube ou Vimeo.'; continue; }
        if (this.compte('video') >= 1) { this.erreur = 'Une seule vidéo par publication.'; continue; }
        if (mo > this.r.video_max_mo) { this.erreur = `« ${f.name} » : ${this.r.video_max_mo} Mo au plus pour une vidéo.`; continue; }
        const duree = await this.dureeVideo(f);
        if (duree > this.r.video_max_secondes + 1) {
          this.erreur = `« ${f.name} » : ${Math.round(this.r.video_max_secondes / 60)} min au plus (cette vidéo dure ${Math.round(duree / 60)} min).`;
          continue;
        }
      }
      this.ajouts.push({ fichier: f, type, apercu: type === 'image' ? URL.createObjectURL(f) : undefined });
    }
  }

  private dureeVideo(f: File): Promise<number> {
    return new Promise(resolve => {
      const v = document.createElement('video');
      v.preload = 'metadata';
      v.onloadedmetadata = () => { URL.revokeObjectURL(v.src); resolve(v.duration || 0); };
      v.onerror = () => resolve(0);
      v.src = URL.createObjectURL(f);
    });
  }

  retirer(i: number): void {
    const a = this.ajouts[i];
    if (a.apercu) URL.revokeObjectURL(a.apercu);
    this.ajouts.splice(i, 1);
  }

  envoyer(brouillon = false): void {
    if (this.envoi) return;
    this.erreur = null;
    if (!this.texte.trim() && !this.ajouts.length && !this.existantes.length && !this.videoLien.trim()) {
      this.erreur = 'Écrivez un texte ou ajoutez une image, une vidéo ou un document.'; return;
    }
    if (this.r.restriction_agences && !this.toutes && !this.agences.size) { this.erreur = 'Choisissez au moins une agence.'; return; }
    if (this.programmer && !this.publieLe) { this.erreur = 'Indiquez la date et l\'heure de publication.'; return; }
    const f = new FormData();
    f.append('texte', this.texte.trim());
    f.append('categorie', String(this.categorie || ''));
    if (this.r.restriction_agences) {
      if (this.toutes || !this.agences.size) f.append('agences', '');
      else this.agences.forEach(id => f.append('agences', String(id)));
    }
    f.append('video_lien', this.videoLien.trim());
    if (this.programmer) f.append('publie_le', new Date(this.publieLe).toISOString());
    else if (this.actualite?.programmee) f.append('publie_le', new Date().toISOString());   // publier tout de suite
    f.append('retirer_le', this.retirerLe ? new Date(this.retirerLe).toISOString() : '');
    f.append('jaime_actifs', String(this.jaime));
    f.append('commentaires_actifs', String(this.commentaires));
    f.append('notifier', String(this.notifier));
    if (this.droits.epingler) f.append('epinglee', String(this.epingler));
    this.ajouts.forEach(a => f.append('fichiers', a.fichier, a.fichier.name));
    if (this.actualite) {
      this.aSupprimer.forEach(id => f.append('supprimer_pieces', String(id)));
      if (['brouillon', 'refusee'].includes(this.actualite.statut) && !brouillon) f.append('publier', 'true');
    } else if (brouillon) f.append('brouillon', 'true');
    this.envoi = true;
    const req = this.actualite ? this.api.modifier(this.actualite.id, f) : this.api.publier(f);
    req.pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: a => { this.envoi = false; this.ajouts.forEach(x => x.apercu && URL.revokeObjectURL(x.apercu)); this.enregistree.emit(a); },
      error: e => { this.envoi = false; this.erreur = messageErreur(e, 'Publication impossible.'); },
    });
  }
}
