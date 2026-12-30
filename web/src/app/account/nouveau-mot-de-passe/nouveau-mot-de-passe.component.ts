// src/app/account/nouveau-mot-de-passe/nouveau-mot-de-passe.component.ts
import { Component, OnInit } from '@angular/core';
import { UntypedFormBuilder, UntypedFormGroup, Validators } from '@angular/forms';
import { Router } from '@angular/router';
import { Store } from '@ngrx/store';
import { finalize } from 'rxjs/operators';
import { UserService } from 'src/app/core/services/user/user.service';
import { TokenStorageService } from 'src/app/core/services/token-storage.service';
import { logout } from 'src/app/store/Authentication/authentication.actions';
import { accueilUtilisateur } from 'src/app/core/helpers/roles';
import { REGLES_MDP, confirmationIdentique, motDePasseRobuste } from '../mot-de-passe-oublie/mot-de-passe-oublie.component';

/**
 * Compte créé par import : le mot de passe provisoire doit être remplacé
 * avant d'utiliser l'application (le serveur refuse les autres écrans).
 */
@Component({
  selector: 'app-nouveau-mot-de-passe',
  templateUrl: './nouveau-mot-de-passe.component.html',
})
export class NouveauMotDePasseComponent implements OnInit {

  form: UntypedFormGroup;
  isLoading = false;
  errorMessage: string | null = null;
  fieldTextType = false;
  regles = REGLES_MDP;
  prenom = '';

  constructor(private fb: UntypedFormBuilder, private userService: UserService,
              private tokenStorage: TokenStorageService, private router: Router, private store: Store) {
    this.form = this.fb.group(
      { ancien: ['', Validators.required], password: ['', [Validators.required, motDePasseRobuste]],
        password2: ['', Validators.required] },
      { validators: confirmationIdentique },
    );
  }

  ngOnInit(): void {
    const user = this.tokenStorage.getUser();
    if (!this.tokenStorage.getAccessToken() || !user) { this.router.navigateByUrl('/auth/login'); return; }
    if (!user.doit_changer_mdp) { this.router.navigateByUrl('/'); return; }
    this.prenom = user.prenom || '';
  }

  regleOk(test: (v: string) => boolean): boolean { return test(this.form.value.password || ''); }

  enregistrer(): void {
    this.form.markAllAsTouched();
    this.errorMessage = null;
    if (this.form.invalid || this.isLoading) return;
    const { ancien, password } = this.form.value;
    if (ancien === password) { this.errorMessage = 'Choisissez un mot de passe différent du mot de passe provisoire.'; return; }
    const user = this.tokenStorage.getUser();
    this.isLoading = true;
    this.userService.changerMotDePasse(user.id, password, ancien)
      .pipe(finalize(() => this.isLoading = false))
      .subscribe({
        next: () => {
          const maj = { ...user, doit_changer_mdp: false };
          this.tokenStorage.saveUser(maj);
          this.router.navigateByUrl(accueilUtilisateur(maj));
        },
        error: err => this.errorMessage = typeof err === 'string' ? err : 'Une erreur est survenue. Réessayez.',
      });
  }

  seDeconnecter(): void { this.store.dispatch(logout()); }
}
