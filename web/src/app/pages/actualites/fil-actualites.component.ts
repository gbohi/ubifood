// Actualités : le fil. Filtres (catégorie, agence, recherche, mes publications),
// « Voir plus », publication et modification. Actualisation automatique toutes
// les 20 s : compteurs (J'aime, commentaires) à jour et bandeau « N nouvelles
// publications » ; pas besoin de recharger la page.
import { Component, DestroyRef, OnDestroy, OnInit, inject } from '@angular/core';
import { ActivatedRoute, Router } from '@angular/router';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { Subject, debounceTime } from 'rxjs';
import { ToastrService } from 'ngx-toastr';
import { Actualite, ActualitesService, DroitsActu } from 'src/app/core/services/actualites/actualites.service';
import { messageErreur, texteBrut } from './actualites-outils';

const ACTUALISATION_FIL_MS = 20000;

@Component({
  selector: 'app-fil-actualites',
  templateUrl: './fil-actualites.component.html',
})
export class FilActualitesComponent implements OnInit, OnDestroy {
  private api = inject(ActualitesService);
  private toastr = inject(ToastrService);
  private route = inject(ActivatedRoute);
  private router = inject(Router);
  private destroyRef = inject(DestroyRef);
  private recherche$ = new Subject<void>();

  readonly brut = texteBrut;
  droits: DroitsActu | null = null;
  actus: Actualite[] = [];
  categorie: number | '' = '';
  agence: number | '' = '';
  q = '';
  mes = false;
  page = 1;
  nbPages = 1;
  total = 0;
  chargement = true;
  erreur: string | null = null;
  nouvelles = 0;
  editeur: { actualite: Actualite | null } | null = null;
  ouvrirId: number | null = null;
  private depuis = '';
  private minuterie: any = null;
  private vus = new Set<number>();

  ngOnInit(): void {
    this.ouvrirId = Number(this.route.snapshot.queryParamMap.get('actualite')) || null;
    this.api.droits().pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: d => { this.droits = d; this.charger(); },
      error: e => { this.chargement = false; this.erreur = messageErreur(e, 'Les actualités ne sont pas disponibles.'); },
    });
    this.recherche$.pipe(debounceTime(400), takeUntilDestroyed(this.destroyRef)).subscribe(() => this.charger());
    this.minuterie = setInterval(() => this.actualiser(), ACTUALISATION_FIL_MS);
  }

  ngOnDestroy(): void { if (this.minuterie) clearInterval(this.minuterie); }

  get epinglees(): Actualite[] { return this.actus.filter(a => a.epinglee && a.statut === 'publiee'); }

  rechercher(): void { this.recherche$.next(); }

  charger(plus = false): void {
    this.page = plus ? this.page + 1 : 1;
    this.chargement = true;
    this.api.fil({ categorie: this.categorie, agence: this.agence, q: this.q.trim(), mes: this.mes ? 1 : undefined,
                   page: this.page, page_size: 10 })
      .pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
        next: r => {
          this.actus = plus ? [...this.actus, ...r.resultats.filter(a => !this.actus.some(x => x.id === a.id))] : r.resultats;
          this.nbPages = r.nb_pages; this.total = r.total; this.chargement = false; this.erreur = null;
          if (!plus) { this.depuis = r.maintenant; this.nouvelles = 0; }
          this.marquerVues(r.resultats);
          if (this.ouvrirId) setTimeout(() => document.getElementById('actu-' + this.ouvrirId)?.scrollIntoView({ behavior: 'smooth', block: 'start' }), 300);
        },
        error: e => { this.chargement = false; this.erreur = messageErreur(e, "Le fil n'a pas pu être chargé."); },
      });
  }

  /** Compteurs à jour et nouvelles publications des autres (sans recharger la page) */
  private actualiser(): void {
    if (document.hidden || !this.depuis || this.mes) return;
    const ids = this.actus.filter(a => a.statut === 'publiee').map(a => a.id).slice(0, 100);
    this.api.nouveautes(this.depuis, ids).pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: n => {
        this.nouvelles = n.nouvelles;
        for (const m of n.maj) {
          const a = this.actus.find(x => x.id === m.id);
          if (a) { a.nb_jaime = m.nb_jaime; a.nb_commentaires = m.nb_commentaires; a.moi_jaime = m.moi_jaime; a.epinglee = m.epinglee; }
        }
        if (n.retirees.length) this.actus = this.actus.filter(a => !n.retirees.includes(a.id) || a.statut !== 'publiee');
      },
      error: () => {},
    });
  }

  voirNouvelles(): void { window.scrollTo({ top: 0, behavior: 'smooth' }); this.charger(); }

  private marquerVues(liste: Actualite[]): void {
    const ids = liste.filter(a => a.statut === 'publiee' && !a.est_auteur && !this.vus.has(a.id)).map(a => a.id);
    ids.forEach(i => this.vus.add(i));
    if (ids.length) this.api.vues(ids).pipe(takeUntilDestroyed(this.destroyRef)).subscribe({ error: () => {} });
  }

  choisirCategorie(c: number | ''): void { this.categorie = c; this.charger(); }
  basculerMes(): void { this.mes = !this.mes; this.charger(); }

  publier(): void { this.editeur = { actualite: null }; }
  modifier(a: Actualite): void { this.editeur = { actualite: a }; }

  enregistree(a: Actualite): void {
    const modif = !!this.editeur?.actualite;
    this.editeur = null;
    this.toastr.success(a.statut === 'en_attente' ? 'Envoyée pour validation : elle sera visible une fois validée.'
      : a.statut === 'brouillon' ? 'Brouillon enregistré (Mes publications).'
      : a.programmee ? 'Publication programmée.' : modif ? 'Publication mise à jour.' : 'Publication en ligne.');
    const i = this.actus.findIndex(x => x.id === a.id);
    if (i >= 0) this.actus[i] = a;
    else if (a.statut === 'publiee' && !a.programmee && !this.mes) this.actus = [a, ...this.actus];
    else if (this.mes) this.charger();
  }

  retirer(id: number): void { this.actus = this.actus.filter(a => a.id !== id); this.total--; }

  allerA(id: number): void { document.getElementById('actu-' + id)?.scrollIntoView({ behavior: 'smooth', block: 'start' }); }

  allerModeration(): void { this.router.navigate(['/actualites/moderation']); }
}
