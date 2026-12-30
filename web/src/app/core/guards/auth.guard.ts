// src/app/core/guards/auth.guard.ts
import { Injectable } from '@angular/core';
import { Router, ActivatedRouteSnapshot, RouterStateSnapshot } from '@angular/router';
import { TokenStorageService } from '../services/token-storage.service';

@Injectable({ providedIn: 'root' })
export class AuthGuard {

  constructor(
    private router: Router,
    private tokenStorage: TokenStorageService
  ) {}

  canActivate(route: ActivatedRouteSnapshot, state: RouterStateSnapshot): boolean {
    if (this.tokenStorage.getAccessToken()) {
      // Compte importé : mot de passe provisoire à remplacer d'abord
      if (this.tokenStorage.getUser()?.doit_changer_mdp) {
        this.router.navigateByUrl('/auth/nouveau-mot-de-passe');
        return false;
      }
      return true;
    }

    // Page de connexion : /auth/login (AccountModule est chargé sous /auth)
    this.router.navigate(['/auth/login'], {
      queryParams: { returnUrl: state.url }
    });
    return false;
  }
}
