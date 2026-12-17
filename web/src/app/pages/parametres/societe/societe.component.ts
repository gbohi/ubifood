// src/app/pages/parametres/societe/societe.component.ts
//
// Paramètres de la société : en-tête des factures PDF (nom, adresse,
// identifiants légaux, logo, mentions de bas de page). Modifiables à tout
// moment par un administrateur ; les factures téléchargées ensuite
// utilisent les nouvelles valeurs (les montants, eux, restent figés).

import { Component, OnInit, DestroyRef, ElementRef, ViewChild, inject } from '@angular/core';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { HttpClient } from '@angular/common/http';
import { UntypedFormBuilder, UntypedFormGroup, Validators } from '@angular/forms';
import { environment } from 'src/environments/environment';

@Component({
  selector: 'app-societe',
  templateUrl: './societe.component.html',
})
export class SocieteComponent implements OnInit {

  breadCrumbItems = [
    { label: 'Paramètres', active: false },
    { label: 'Société (en-tête des factures)', active: true },
  ];

  @ViewChild('logoInput') logoInput?: ElementRef<HTMLInputElement>;

  form!: UntypedFormGroup;
  logoUrl: string | null = null;
  nouveauLogo: File | null = null;
  apercuNouveauLogo: string | null = null;
  supprimerLogo = false;

  isLoading = true;
  isSaving = false;
  message: string | null = null;
  erreur: string | null = null;
  derniereModification: string | null = null;

  private destroyRef = inject(DestroyRef);
  private url = `${environment.apiUrl}/api/api/parametres-societe/`;

  constructor(private http: HttpClient, private fb: UntypedFormBuilder) {}

  /** Étapes du suivi des repas : active, notification push, déclenchement automatique */
  etapesSuivi: Record<string, { actif: boolean; push: boolean; auto?: boolean; auto_heures?: number | null }> = {
    confirmee: { actif: true, push: true }, preparation: { actif: true, push: false, auto_heures: 2 },
    en_route: { actif: true, push: false }, arrive: { actif: true, push: true, auto: true },
    retire: { actif: true, push: true },
  };
  readonly lignesSuivi = [
    { code: 'confirmee', libelle: 'Commande confirmée', detail: 'À la commande', icone: 'ri-check-line' },
    { code: 'preparation', libelle: 'En préparation', detail: 'Bouton « Préparation » du prestataire', icone: 'ri-fire-line' },
    { code: 'en_route', libelle: 'En route vers l\'agence', detail: 'Bouton « Livraison partie »', icone: 'ri-truck-line' },
    { code: 'arrive', libelle: 'Arrivé, retrait ouvert', detail: 'Bouton « Arrivé au comptoir »', icone: 'ri-store-2-line' },
    { code: 'retire', libelle: 'Repas retiré', detail: 'Au scan du badge · notification toujours envoyée', icone: 'ri-hand-heart-line' },
  ];

  ngOnInit(): void {
    this.form = this.fb.group({
      nom:                ['', [Validators.maxLength(255)]],
      adresse:            [''],
      ville:              ['', [Validators.maxLength(100)]],
      telephone:          ['', [Validators.maxLength(100)]],
      email:              ['', [Validators.email]],
      site_web:           ['', [Validators.maxLength(255)]],
      identifiant_fiscal: ['', [Validators.maxLength(100)]],
      registre_commerce:  ['', [Validators.maxLength(100)]],
      pied_de_page:       [''],
      // Cantine : heures avant le début du jour du menu (minuit)
      delai_commande_heures:   [48, [Validators.required, Validators.min(0), Validators.max(720), Validators.pattern(/^\d+$/)]],
      delai_annulation_heures: [48, [Validators.required, Validators.min(0), Validators.max(720), Validators.pattern(/^\d+$/)]],
      // Note d'un prestataire / d'un plat affichée à partir de ce nombre d'avis (sinon « Nouveau »)
      seuil_avis_note:         [5, [Validators.required, Validators.min(0), Validators.max(1000), Validators.pattern(/^\d+$/)]],
      // Planning des équipes (équipes réservées aux employés programmés, ex. Nuit)
      planning_annulation_auto:        [true],
      planning_remboursement_auto:     [true],
      planning_notif_employe:          [true],
      planning_notif_admin:            [true],
      planning_notif_gestionnaire:     [true],
      planning_notif_comptable:        [true],
      planning_notif_prestataire:      [true],
      planning_notifier_programmation: [true],
      planning_rappel_actif:           [true],
      planning_rappel_jours:           [1, [Validators.required, Validators.min(0), Validators.max(14), Validators.pattern(/^\d+$/)]],
      planning_saisie_gestionnaire:    [true],
      planning_commande_tardive:       [false],
      planning_commande_tardive_heures: [12, [Validators.required, Validators.min(0), Validators.max(72), Validators.pattern(/^\d+$/)]],
      // Suivi des repas (les étapes sont dans `etapesSuivi`, envoyées en JSON)
      suivi_rappel_actif:        [true],
      suivi_rappel_minutes:      [30, [Validators.required, Validators.min(0), Validators.max(240), Validators.pattern(/^\d+$/)]],
      suivi_incidents_actif:     [true],
      suivi_preferences_employe: [true],
      // Retrait au comptoir par badge d'accès
      badge_validation_auto:     [true],
      badge_alerte_perdu:        [true],
      badge_obligatoire:         [false],
      // Modes de paiement des repas proposés aux employés (au moins un actif)
      paiement_compte_actif:     [true],
      paiement_retenue_actif:    [true],
    });
    this.http.get<any>(this.url)
      .pipe(takeUntilDestroyed(this.destroyRef))
      .subscribe({
        next: data => { this._appliquer(data); this.isLoading = false; },
        error: err => { this.erreur = typeof err === 'string' ? err : 'Chargement impossible'; this.isLoading = false; },
      });
  }

  /** Exemple lisible : « Exemple — menu du mercredi : jusqu'au dimanche à minuit. » */
  exempleDelai(champ: 'delai_commande_heures' | 'delai_annulation_heures'): string {
    const heures = Number(this.form?.get(champ)?.value);
    if (!Number.isInteger(heures) || heures < 0 || heures > 720) return '';
    const debutMenu = new Date(2026, 0, 7);  // un mercredi, à minuit
    const limite = new Date(debutMenu.getTime() - heures * 3600 * 1000);
    const jours = ['dimanche', 'lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi'];
    const hh = `${String(limite.getHours()).padStart(2, '0')}:${String(limite.getMinutes()).padStart(2, '0')}`;
    if (heures > 6 * 24) {
      return `Exemple — menu du mercredi : fermeture ${Math.floor(heures / 24)} jours${heures % 24 ? ` et ${heures % 24} h` : ''} avant.`;
    }
    // 00:00 se lit « minuit » du jour précédent (fin de journée)
    const quand = hh === '00:00'
      ? `${jours[(limite.getDay() + 6) % 7]} à minuit`
      : `${jours[limite.getDay()]} à ${hh}`;
    return `Exemple — menu du mercredi : jusqu'au ${quand}.`;
  }

  private _appliquer(data: any): void {
    this.form.patchValue(data);
    if (data.suivi_etapes) this.etapesSuivi = JSON.parse(JSON.stringify(data.suivi_etapes));
    this.logoUrl = data.logo_url ? `${environment.apiUrl}${data.logo_url}` : null;
    this.derniereModification = data.updated_at;
    this.nouveauLogo = null;
    this.apercuNouveauLogo = null;
    this.supprimerLogo = false;
    this.reinitialiserChampFichier();
  }

  /** Vide le <input type="file"> pour pouvoir re-choisir le même fichier. */
  private reinitialiserChampFichier(): void {
    if (this.logoInput?.nativeElement) this.logoInput.nativeElement.value = '';
  }

  /** Choix invalide : on oublie le fichier et l'aperçu, et on vide le champ. */
  private rejeterLogo(message: string): void {
    this.erreur = message;
    this.nouveauLogo = null;
    this.apercuNouveauLogo = null;
    this.reinitialiserChampFichier();
  }

  onLogoChoisi(event: Event): void {
    const fichier = (event.target as HTMLInputElement).files?.[0] ?? null;
    this.erreur = null;
    if (!fichier) return;
    if (!['image/png', 'image/jpeg'].includes(fichier.type)) {
      this.rejeterLogo('Le logo doit être une image PNG ou JPEG.');
      return;
    }
    if (fichier.size > 2 * 1024 * 1024) {
      this.rejeterLogo('Le logo ne doit pas dépasser 2 Mo.');
      return;
    }
    this.nouveauLogo = fichier;
    this.supprimerLogo = false;
    const lecteur = new FileReader();
    lecteur.onload = () => {
      // Ignore une lecture terminée après un autre choix / un retrait
      if (this.nouveauLogo === fichier) this.apercuNouveauLogo = lecteur.result as string;
    };
    lecteur.readAsDataURL(fichier);
  }

  retirerLogo(): void {
    this.nouveauLogo = null;
    this.apercuNouveauLogo = null;
    this.supprimerLogo = true;
    this.reinitialiserChampFichier();
  }

  get aucunModePaiement(): boolean {
    return !!this.form && !this.form.get('paiement_compte_actif')?.value && !this.form.get('paiement_retenue_actif')?.value;
  }

  enregistrer(): void {
    if (this.form.invalid || this.aucunModePaiement) {
      this.form.markAllAsTouched();
      return;
    }
    const donnees = new FormData();
    Object.entries(this.form.value).forEach(([cle, valeur]) => donnees.append(cle, (valeur as string) ?? ''));
    donnees.append('suivi_etapes', JSON.stringify(this.etapesSuivi));
    if (this.nouveauLogo) donnees.append('logo', this.nouveauLogo);
    if (this.supprimerLogo) donnees.append('supprimer_logo', 'true');

    this.isSaving = true;
    this.message = null;
    this.erreur = null;
    this.http.patch<any>(this.url, donnees)
      .pipe(takeUntilDestroyed(this.destroyRef))
      .subscribe({
        next: data => {
          this._appliquer(data);
          this.isSaving = false;
          this.message = 'Paramètres enregistrés. Les délais s\'appliquent immédiatement ; les prochaines factures utiliseront ces informations.';
        },
        error: err => {
          this.isSaving = false;
          this.erreur = typeof err === 'string' ? err : 'Enregistrement impossible';
        },
      });
  }
}
