// Actualités › Réglages (administrateurs) : activation, J'aime, commentaires,
// restriction par agence, vidéos, notifications, tailles ; droits par rôle
// (publier, sans validation, modérer) ; exceptions par personne ; catégories.
import { Component, DestroyRef, OnInit, inject } from '@angular/core';
import { HttpClient } from '@angular/common/http';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { Subject, debounceTime, switchMap, of, catchError } from 'rxjs';
import { ToastrService } from 'ngx-toastr';
import { environment } from 'src/environments/environment';
import { ActualitesService, ParametresActus } from 'src/app/core/services/actualites/actualites.service';
import { messageErreur } from './actualites-outils';

@Component({
  selector: 'app-parametres-actualites',
  templateUrl: './parametres-actualites.component.html',
})
export class ParametresActualitesComponent implements OnInit {
  private api = inject(ActualitesService);
  private http = inject(HttpClient);
  private toastr = inject(ToastrService);
  private destroyRef = inject(DestroyRef);
  private recherche$ = new Subject<string>();

  p: ParametresActus | null = null;
  erreur: string | null = null;
  envoi = false;
  nouvelleCategorie = '';
  readonly roles = ['admin', 'communication', 'gestionnaire', 'employe'];
  readonly interrupteurs: { cle: keyof ParametresActus; titre: string; aide: string }[] = [
    { cle: 'actif', titre: 'Actualités activées', aide: 'Désactivé : le menu et l\'onglet disparaissent pour les employés.' },
    { cle: 'jaime_actifs', titre: 'J\'aime', aide: 'Désactivé partout ; sinon, désactivable publication par publication.' },
    { cle: 'commentaires_actifs', titre: 'Commentaires', aide: 'Désactivé partout ; sinon, désactivable publication par publication.' },
    { cle: 'restriction_agences', titre: 'Restreindre par agence', aide: 'Publier pour certaines agences seulement ; désactivé : tout le monde voit tout.' },
    { cle: 'videos_hebergees', titre: 'Vidéos hébergées', aide: 'Fichier MP4 envoyé avec la publication.' },
    { cle: 'liens_video', titre: 'Liens vidéo YouTube / Vimeo', aide: 'La vidéo est lue dans la publication.' },
    { cle: 'notifier_publication', titre: 'Notifier chaque nouvelle publication', aide: 'Notification sur le téléphone et dans l\'application.' },
  ];

  // Exceptions
  rechercheUser = '';
  resultats: { id: number; nom: string; matricule: string }[] = [];
  choisi: { id: number; nom: string; matricule: string } | null = null;
  excPublier = true;
  excSansValidation = false;

  ngOnInit(): void {
    this.charger();
    this.recherche$.pipe(
      debounceTime(300),
      switchMap(t => t.trim().length < 2 ? of({ results: [] }) :
        this.http.get<any>(`${environment.apiUrl}/api/api/users/`, { params: { search: t.trim(), page_size: 8 } }).pipe(catchError(() => of({ results: [] })))),
      takeUntilDestroyed(this.destroyRef),
    ).subscribe(r => this.resultats = (r?.results ?? r ?? []).map((u: any) => ({ id: u.id, nom: `${u.nom} ${u.prenom}`.trim(), matricule: u.username })));
  }

  charger(): void {
    this.api.parametres().pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: p => { this.p = p; this.erreur = null; },
      error: e => this.erreur = messageErreur(e, 'Réservé aux administrateurs.'),
    });
  }

  valeur(cle: keyof ParametresActus): boolean { return !!this.p?.[cle]; }
  basculer(cle: keyof ParametresActus): void { if (this.p) (this.p as any)[cle] = !this.p[cle]; }

  droit(role: string, k: 'publier' | 'sans_validation' | 'moderer'): boolean { return !!this.p?.droits[role]?.[k]; }
  basculerDroit(role: string, k: 'publier' | 'sans_validation' | 'moderer'): void {
    if (!this.p || role === 'admin') return;
    const d = this.p.droits[role];
    d[k] = !d[k];
    if (k === 'publier' && !d.publier) d.sans_validation = false;
    if (k === 'sans_validation' && d.sans_validation) d.publier = true;
  }

  ajouterCategorie(): void {
    const l = this.nouvelleCategorie.trim();
    if (!l || !this.p) return;
    if (this.p.categories.some(c => c.libelle.toLowerCase() === l.toLowerCase())) { this.toastr.warning('Cette catégorie existe déjà.'); return; }
    this.p.categories.push({ libelle: l, actif: true });
    this.nouvelleCategorie = '';
  }

  monter(i: number): void {
    if (!this.p || i === 0) return;
    const c = this.p.categories;
    [c[i - 1], c[i]] = [c[i], c[i - 1]];
  }

  retirerCategorie(i: number): void { this.p?.categories.splice(i, 1); }

  enregistrer(): void {
    if (!this.p || this.envoi) return;
    this.envoi = true;
    const { exceptions, libelles_roles, ...donnees } = this.p;
    this.api.enregistrerParametres(donnees).pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: p => { this.p = p; this.envoi = false; this.toastr.success('Réglages des actualités enregistrés.'); },
      error: e => { this.envoi = false; this.toastr.error(messageErreur(e, 'Enregistrement impossible.')); },
    });
  }

  chercher(): void { this.choisi = null; this.recherche$.next(this.rechercheUser); }
  choisir(u: { id: number; nom: string; matricule: string }): void { this.choisi = u; this.resultats = []; this.rechercheUser = `${u.nom} (${u.matricule})`; }

  ajouterException(): void {
    if (!this.choisi) return;
    this.api.ajouterException(this.choisi.id, this.excPublier, this.excPublier && this.excSansValidation)
      .pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
        next: () => { this.choisi = null; this.rechercheUser = ''; this.toastr.success('Exception enregistrée.'); this.charger(); },
        error: e => this.toastr.error(messageErreur(e, 'Exception impossible.')),
      });
  }

  supprimerException(id: number): void {
    this.api.supprimerException(id).pipe(takeUntilDestroyed(this.destroyRef)).subscribe({ next: () => this.charger() });
  }
}
