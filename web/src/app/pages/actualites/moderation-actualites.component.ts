// Actualités › Modération : publications à valider (publier / refuser avec
// motif), signalements (masquer / ignorer), contenus masqués (rétablir).
import { Component, DestroyRef, OnInit, inject } from '@angular/core';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { ToastrService } from 'ngx-toastr';
import { ActualitesService, ModerationActus, ilYA } from 'src/app/core/services/actualites/actualites.service';
import { couleurAuteur, messageErreur } from './actualites-outils';

@Component({
  selector: 'app-moderation-actualites',
  templateUrl: './moderation-actualites.component.html',
})
export class ModerationActualitesComponent implements OnInit {
  private api = inject(ActualitesService);
  private toastr = inject(ToastrService);
  private destroyRef = inject(DestroyRef);

  onglet: 'valider' | 'signalements' | 'masquees' = 'valider';
  d: ModerationActus | null = null;
  chargement = true;
  erreur: string | null = null;
  readonly ilYA = ilYA;
  readonly couleur = couleurAuteur;

  ngOnInit(): void { this.charger(); }

  charger(): void {
    this.chargement = true;
    this.api.moderation().pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: d => { this.d = d; this.chargement = false; this.erreur = null; },
      error: e => { this.chargement = false; this.erreur = messageErreur(e, 'La modération est réservée aux modérateurs.'); },
    });
  }

  moderer(id: number, action: 'valider' | 'refuser' | 'retablir'): void {
    let motif = '';
    if (action === 'refuser') {
      const m = prompt("Motif du refus (envoyé à l'auteur) :");
      if (!m?.trim()) return;
      motif = m.trim();
    }
    this.api.moderer(id, action, motif).pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: () => { this.toastr.success(action === 'valider' ? 'Publication en ligne.' : action === 'refuser' ? 'Publication refusée.' : 'Publication rétablie.'); this.charger(); },
      error: e => this.toastr.error(messageErreur(e, 'Action impossible.')),
    });
  }

  traiter(ids: number[], action: 'masquer' | 'ignorer'): void {
    this.api.traiterSignalements(ids, action).pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: () => { this.toastr.success(action === 'masquer' ? 'Contenu masqué.' : 'Signalement ignoré.'); this.charger(); },
      error: e => this.toastr.error(messageErreur(e, 'Action impossible.')),
    });
  }
}
