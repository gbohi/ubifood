// src/app/account/login/login.component.ts
import { Component, OnInit, DestroyRef, inject } from '@angular/core';
import { UntypedFormBuilder, UntypedFormGroup, Validators } from '@angular/forms';
import { ActivatedRoute, Router } from '@angular/router';
import { Store } from '@ngrx/store';
import { Actions, ofType } from '@ngrx/effects';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { TokenStorageService } from 'src/app/core/services/token-storage.service';
import { login, loginFailure, loginSuccess } from 'src/app/store/Authentication/authentication.actions';
import { WebNotificationService } from 'src/app/core/services/web-notification.service'; // ✅ AJOUTÉ
import { POPUP_APRES_CONNEXION } from 'src/app/core/helpers/popup-connexion';

@Component({
  selector: 'app-login',
  templateUrl: './login.component.html',
  styleUrls: ['./login.component.scss']
})
export class LoginComponent implements OnInit {

  loginForm!: UntypedFormGroup;
  submitted = false;
  fieldTextType = false;
  isLoading = false;
  errorMessage: string | null = null;

  private destroyRef = inject(DestroyRef);

  constructor(
    private formBuilder: UntypedFormBuilder,
    private route: ActivatedRoute,
    private router: Router,
    private store: Store,
    private actions$: Actions,
    private tokenStorage: TokenStorageService,
    private webNotif: WebNotificationService, // ✅ AJOUTÉ
  ) {}

  ngOnInit(): void {
    // Formulaire créé d'abord : le gabarit en a besoin même en cas de redirection
    this.loginForm = this.formBuilder.group({
      username: ['', [Validators.required]],
      password: ['', [Validators.required]],
    });

    // Déjà connecté → aller à la page demandée (ou à l'accueil)
    if (this.tokenStorage.getAccessToken()) {
      this.router.navigateByUrl(this.tokenStorage.getUser()?.doit_changer_mdp
        ? '/auth/nouveau-mot-de-passe' : this.destinationApresConnexion());
      return;
    }

    // Erreur de connexion → afficher le message
    this.actions$.pipe(
      ofType(loginFailure),
      takeUntilDestroyed(this.destroyRef)
    ).subscribe(({ error }) => {
      this.errorMessage = error;
      this.isLoading = false;
    });

    // Connexion réussie → enregistrer token FCM + rediriger
    this.actions$.pipe(
      ofType(loginSuccess),
      takeUntilDestroyed(this.destroyRef)
    ).subscribe(({ user }) => {
      // Compte importé : choisir son mot de passe avant tout le reste
      if ((user as any)?.doit_changer_mdp) {
        this.router.navigateByUrl('/auth/nouveau-mot-de-passe');
        return;
      }
      // Fenêtre d'information à afficher une fois arrivé dans l'application
      try { sessionStorage.setItem(POPUP_APRES_CONNEXION, '1'); } catch { /* facultatif */ }
      // Redirection d'abord : la demande d'autorisation des notifications
      // ne doit pas retarder l'arrivée sur la page.
      this.router.navigateByUrl(this.destinationApresConnexion()).finally(() =>
        // Token JWT disponible à ce stade → l'envoi du token FCM au backend fonctionnera
        this.webNotif.requestPermissionAndSaveToken());
    });
  }

  /**
   * Page demandée avant la connexion : uniquement une adresse interne
   * (« /… » mais pas « //… », qui pointerait vers un autre site).
   */
  private destinationApresConnexion(): string {
    const url: string = this.route.snapshot.queryParams['returnUrl'] || '';
    const interne = url.startsWith('/') && !url.startsWith('//') && !url.startsWith('/auth/');
    return interne ? url : '/';
  }

  get f() { return this.loginForm.controls; }

  onSubmit(): void {
    this.submitted = true;
    this.errorMessage = null;
    if (this.loginForm.invalid) return;
    this.isLoading = true;
    this.store.dispatch(login({
      username: this.f['username'].value,
      password: this.f['password'].value,
    }));
  }

  toggleFieldTextType(): void {
    this.fieldTextType = !this.fieldTextType;
  }
}
