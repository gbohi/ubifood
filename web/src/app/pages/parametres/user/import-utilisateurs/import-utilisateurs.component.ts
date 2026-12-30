// src/app/pages/parametres/user/import-utilisateurs/import-utilisateurs.component.ts
//
// Import des utilisateurs depuis un fichier Excel / CSV (administrateurs).
// Le fichier est lu dans le navigateur ; le serveur contrôle chaque ligne
// (aperçu) puis crée les comptes après confirmation. Les nouveaux comptes
// reçoivent un mot de passe provisoire à changer à la première connexion.

import { Component } from '@angular/core';
import { HttpClient } from '@angular/common/http';
import { ToastrService } from 'ngx-toastr';
import { forkJoin, of } from 'rxjs';
import { catchError } from 'rxjs/operators';
import * as XLSX from 'xlsx';
import { environment } from 'src/environments/environment';
import { LIBELLES_ROLES } from 'src/app/core/helpers/roles';
import { REGLES_MDP } from 'src/app/account/mot-de-passe-oublie/mot-de-passe-oublie.component';

type Champ = 'matricule' | 'nom' | 'prenom' | 'agence' | 'categorie' | 'service' | 'poste' | 'email'
  | 'telephone' | 'equipe' | 'roles' | 'date_debut' | 'badge';

export interface LigneImportUtilisateur {
  ligne: number; matricule: string; nom: string; agence: string; badge: string;
  statut: 'a_creer' | 'a_mettre_a_jour' | 'ignore' | 'erreur' | 'cree' | 'mis_a_jour'; resultat: string;
}
export interface ResultatImportUtilisateurs {
  apercu: boolean; total: number; lignes: LigneImportUtilisateur[];
  a_creer: number; a_mettre_a_jour: number; ignore: number; erreur: number; cree: number; mis_a_jour: number;
}

/** Colonnes du modèle, dans l'ordre (libellé, champ, obligatoire) */
export const COLONNES_IMPORT: { libelle: string; champ: Champ; obligatoire: boolean }[] = [
  { libelle: 'Matricule', champ: 'matricule', obligatoire: true },
  { libelle: 'Nom', champ: 'nom', obligatoire: true },
  { libelle: 'Prénom', champ: 'prenom', obligatoire: true },
  { libelle: 'Agence', champ: 'agence', obligatoire: true },
  { libelle: 'Catégorie de salarié', champ: 'categorie', obligatoire: true },
  { libelle: 'Service', champ: 'service', obligatoire: false },
  { libelle: 'Poste', champ: 'poste', obligatoire: false },
  { libelle: 'E-mail', champ: 'email', obligatoire: false },
  { libelle: 'Téléphone', champ: 'telephone', obligatoire: false },
  { libelle: 'Équipe', champ: 'equipe', obligatoire: false },
  { libelle: 'Rôles', champ: 'roles', obligatoire: false },
  { libelle: 'Date de début', champ: 'date_debut', obligatoire: false },
  { libelle: 'Numéro de badge', champ: 'badge', obligatoire: false },
];

const sansAccents = (t: any) => String(t ?? '').toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').trim();

/** Champ correspondant à un intitulé de colonne (modèle ou fichier RH) */
export function champDeColonne(intitule: string): Champ | null {
  const c = sansAccents(intitule);
  if (!c) return null;
  if (/matricule|username|identifiant de connexion/.test(c)) return 'matricule';
  if (/prenom/.test(c)) return 'prenom';
  if (/^nom( de famille)?$|^nom\b(?!.*complet)/.test(c)) return 'nom';
  if (/agence|site/.test(c)) return 'agence';
  if (/categorie/.test(c)) return 'categorie';
  if (/badge|carte d'acces/.test(c)) return 'badge';
  if (/mail/.test(c)) return 'email';
  if (/telephon|contact|portable|mobile|cellulaire/.test(c)) return 'telephone';
  if (/equipe/.test(c)) return 'equipe';
  if (/role/.test(c)) return 'roles';
  if (/date|debut|embauche|entree/.test(c)) return 'date_debut';
  if (/service|departement|direction/.test(c)) return 'service';
  if (/poste|fonction/.test(c)) return 'poste';
  return null;
}

@Component({
  selector: 'app-import-utilisateurs',
  templateUrl: './import-utilisateurs.component.html',
})
export class ImportUtilisateursComponent {

  private readonly api = `${environment.apiUrl}/api/api`;
  readonly colonnes = COLONNES_IMPORT;
  readonly regles = REGLES_MDP;

  fichier = '';
  lignesFichier: Record<string, any>[] = [];
  resultat: ResultatImportUtilisateurs | null = null;
  enCours = false;
  filtre: 'tout' | 'a_creer' | 'a_mettre_a_jour' | 'ignore' | 'erreur' = 'tout';
  mettreAJour = false;
  motDePasse = '';
  voirMdp = false;
  modeleEnCours = false;

  constructor(private http: HttpClient, private toastr: ToastrService) {}

  get mdpOk(): boolean { return this.regles.every(r => r.test(this.motDePasse)); }
  regleOk(test: (v: string) => boolean): boolean { return test(this.motDePasse); }

  get peutConfirmer(): boolean {
    const r = this.resultat;
    if (!r || !r.apercu || this.enCours) return false;
    if (!r.a_creer && !r.a_mettre_a_jour) return false;
    return !r.a_creer || this.mdpOk;
  }

  get libelleConfirmer(): string {
    const r = this.resultat;
    if (!r) return '';
    const p: string[] = [];
    if (r.a_creer) p.push(`Créer ${r.a_creer} compte(s)`);
    if (r.a_mettre_a_jour) p.push(`${r.a_creer ? 'mettre' : 'Mettre'} à jour ${r.a_mettre_a_jour} compte(s)`);
    return p.join(' et ');
  }

  get lignesAffichees(): LigneImportUtilisateur[] {
    const l = this.resultat?.lignes ?? [];
    if (this.filtre === 'tout') return l;
    return l.filter(x => x.statut === this.filtre
      || (this.filtre === 'a_creer' && x.statut === 'cree')
      || (this.filtre === 'a_mettre_a_jour' && x.statut === 'mis_a_jour'));
  }

  classeStatut(s: string): string {
    return { a_creer: 't-ve', cree: 't-ve', a_mettre_a_jour: 't-bl', mis_a_jour: 't-bl', ignore: 't-gr', erreur: 't-ro' }[s] ?? 't-gr';
  }

  lireFichier(ev: Event): void {
    const input = ev.target as HTMLInputElement;
    const f = input.files?.[0];
    input.value = '';
    if (!f) return;
    const lecteur = new FileReader();
    lecteur.onload = () => {
      try {
        const csv = f.name.toLowerCase().endsWith('.csv');
        const wb = csv ? XLSX.read(new TextDecoder('utf-8').decode(lecteur.result as ArrayBuffer), { type: 'string', raw: true })
                       : XLSX.read(lecteur.result, { type: 'array' });
        // raw: false → matricules et numéros gardés tels qu'écrits (zéros en tête), dates formatées
        const lignes = XLSX.utils.sheet_to_json<any[]>(wb.Sheets[wb.SheetNames[0]], { header: 1, defval: '', raw: false, dateNF: 'dd/mm/yyyy' });
        const entete = (lignes[0] ?? []).map(c => champDeColonne(String(c)));
        if (!entete.includes('matricule')) {
          this.toastr.error("Colonne « Matricule » introuvable : utilisez le modèle (en-têtes sur la première ligne).");
          return;
        }
        this.lignesFichier = lignes.slice(1).map((l, n) => {
          const o: Record<string, any> = { ligne: n + 2 };
          entete.forEach((champ, i) => { if (champ && !o[champ]) o[champ] = String(l[i] ?? '').trim(); });
          return o;
        }).filter(o => COLONNES_IMPORT.some(c => o[c.champ]));
        this.fichier = f.name;
        this.resultat = null;
        if (!this.lignesFichier.length) { this.toastr.warning('Aucune ligne trouvée dans le fichier.'); return; }
        this.envoyer(true);
      } catch {
        this.toastr.error('Fichier illisible.');
      }
    };
    lecteur.readAsArrayBuffer(f);
  }

  envoyer(apercu: boolean): void {
    if (!this.lignesFichier.length || this.enCours) return;
    this.enCours = true;
    const corps: any = { lignes: this.lignesFichier, apercu, mettre_a_jour: this.mettreAJour };
    if (!apercu && this.resultat?.a_creer) corps.mot_de_passe = this.motDePasse;
    this.http.post<ResultatImportUtilisateurs>(`${this.api}/users/import/`, corps).subscribe({
      next: r => {
        this.enCours = false;
        this.resultat = r;
        this.filtre = 'tout';
        if (!apercu) {
          const p = [r.cree ? `${r.cree} compte(s) créé(s)` : '', r.mis_a_jour ? `${r.mis_a_jour} mis à jour` : ''].filter(Boolean);
          this.toastr.success(`${p.join(', ') || 'Aucun changement'}.`);
          if (r.erreur) this.toastr.warning(`${r.erreur} ligne(s) en erreur : voir le détail.`);
          this.lignesFichier = [];
          this.motDePasse = '';
        }
      },
      error: e => {
        this.enCours = false;
        this.toastr.error(typeof e === 'string' ? e : 'Import impossible.');
      },
    });
  }

  changerMiseAJour(): void {
    if (this.resultat?.apercu) this.envoyer(true);
  }

  annuler(): void {
    this.lignesFichier = [];
    this.resultat = null;
    this.fichier = '';
    this.motDePasse = '';
  }

  /** Modèle Excel : la feuille à remplir, puis les valeurs acceptées (référentiels actuels) */
  modele(): void {
    if (this.modeleEnCours) return;
    this.modeleEnCours = true;
    const liste = (url: string) => this.http.get<any>(`${this.api}/allnopagin/${url}/`).pipe(
      catchError(() => of([])));
    forkJoin({ agences: liste('agences'), categories: liste('categoriesalaries'), services: liste('services'),
               postes: liste('postes'), equipes: liste('typeequipes') }).subscribe(ref => {
      this.modeleEnCours = false;
      const tab = (x: any) => Array.isArray(x) ? x : (x?.results ?? []);
      const feuille = XLSX.utils.aoa_to_sheet([
        COLONNES_IMPORT.map(c => c.libelle + (c.obligatoire ? ' *' : '')),
        ['01401', 'KOUASSI', 'Awa', tab(ref.agences)[0]?.nom_agence ?? 'Siège', tab(ref.categories)[0]?.libelle ?? 'Cadre',
         '', '', 'awa.kouassi@ubipharm.ci', '0700000000', '', 'Employé', '', ''],
      ]);
      feuille['!cols'] = COLONNES_IMPORT.map(c => ({ wch: Math.max(14, c.libelle.length + 4) }));
      const colonnesRef: [string, string[]][] = [
        ['Agence', tab(ref.agences).map((a: any) => a.nom_agence)],
        ['Catégorie de salarié', tab(ref.categories).map((c: any) => c.libelle)],
        ['Service', tab(ref.services).map((s: any) => s.libelle_service)],
        ['Poste', tab(ref.postes).map((p: any) => p.libelle)],
        ['Équipe', tab(ref.equipes).map((e: any) => e.libelle)],
        ['Rôles (séparés par une virgule)', Object.entries(LIBELLES_ROLES)
          .filter(([code]) => !['prestataire', 'agent_comptoir'].includes(code)).map(([, l]) => l)],
      ];
      const hauteur = Math.max(...colonnesRef.map(([, v]) => v.length));
      const valeurs = XLSX.utils.aoa_to_sheet([
        colonnesRef.map(([t]) => t),
        ...Array.from({ length: hauteur }, (_, i) => colonnesRef.map(([, v]) => v[i] ?? '')),
      ]);
      valeurs['!cols'] = colonnesRef.map(() => ({ wch: 30 }));
      const aide = XLSX.utils.aoa_to_sheet([
        ['Import des utilisateurs UbiFood'],
        ['* colonnes obligatoires. Une ligne par personne, en-têtes sur la première ligne.'],
        ['Matricule : identifiant de connexion (gardez les zéros en tête : cellules au format Texte).'],
        ['Agence, catégorie, service, poste, équipe : valeurs de la feuille « Valeurs acceptées ».'],
        ['Rôles : vide = Employé. Plusieurs rôles séparés par une virgule (ex. « Employé, Caissier »).'],
        ['Date de début : jj/mm/aaaa, vide = aujourd\'hui.'],
        ['Numéro de badge : facultatif, associe le badge d\'accès au compte.'],
      ]);
      aide['!cols'] = [{ wch: 100 }];
      const wb = XLSX.utils.book_new();
      XLSX.utils.book_append_sheet(wb, feuille, 'Utilisateurs');
      XLSX.utils.book_append_sheet(wb, valeurs, 'Valeurs acceptées');
      XLSX.utils.book_append_sheet(wb, aide, 'Mode d\'emploi');
      XLSX.writeFile(wb, 'modele-import-utilisateurs.xlsx');
    });
  }
}
