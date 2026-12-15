// Accueil : les 3 dernières actualités (masqué si aucune ou sans accès)
import { Component, DestroyRef, OnInit, inject } from '@angular/core';
import { CommonModule } from '@angular/common';
import { RouterModule } from '@angular/router';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { Actualite, ActualitesService, ilYA } from 'src/app/core/services/actualites/actualites.service';

@Component({
  selector: 'app-dernieres-actualites',
  standalone: true,
  imports: [CommonModule, RouterModule],
  template: `
@if (actus.length) {
  <div class="acc-carte da-carte">
    <h3><i class="ri-newspaper-line"></i>Actualités <a class="acc-lien" routerLink="/actualites">Tout voir</a></h3>
    @for (a of actus; track a.id) {
      <a class="da-ligne" routerLink="/actualites" [queryParams]="{ actualite: a.id }">
        @if (a.images.length) { <img [src]="a.images[0].url" alt=""> } @else { <span class="da-ic"><i class="ri-article-line"></i></span> }
        <span class="da-txt">
          <b>{{ a.auteur.nom }}@if (a.epinglee) { <i class="ri-pushpin-2-fill da-epingle"></i> }</b>
          <span>{{ (brut(a.texte) || (a.documents.length ? a.documents[0].nom : 'Publication')) | slice: 0:110 }}</span>
          <small>{{ ilYA(a.publie_le) }}@if (a.nb_jaime) { · <i class="ri-thumb-up-line"></i> {{ a.nb_jaime }} }@if (a.nb_commentaires) { · <i class="ri-chat-3-line"></i> {{ a.nb_commentaires }} }</small>
        </span>
      </a>
    }
  </div>
}`,
  styles: [`
.da-carte h3 { display: flex; align-items: center; }
.da-ligne { display: flex; gap: 10px; align-items: center; padding: 8px 0; border-bottom: 1px solid #EEF2F7; color: #092440; text-decoration: none; }
.da-ligne:last-child { border-bottom: 0; }
.da-ligne img, .da-ic { width: 52px; height: 52px; border-radius: 10px; object-fit: cover; flex: none; }
.da-ic { background: #E8F0FD; color: #0F3A6E; display: flex; align-items: center; justify-content: center; font-size: 22px; }
.da-txt { min-width: 0; display: flex; flex-direction: column; font-size: 13px; }
.da-txt b { font-size: 13px; } .da-txt span { color: #2B4466; overflow: hidden; text-overflow: ellipsis; display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; }
.da-txt small { color: #8A9BB2; font-size: 11.5px; } .da-epingle { color: #B26A00; margin-left: 4px; }
`],
})
export class DernieresActualitesComponent implements OnInit {
  private api = inject(ActualitesService);
  private destroyRef = inject(DestroyRef);
  actus: Actualite[] = [];
  readonly ilYA = ilYA;
  brut(t: string): string { return (t || '').replace(/\*\*/g, '').replace(/\s+/g, ' ').trim(); }

  ngOnInit(): void {
    this.api.fil({ page_size: 3 }).pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: r => this.actus = r.resultats, error: () => this.actus = [],
    });
  }
}
