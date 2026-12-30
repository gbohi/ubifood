import { NgModule } from '@angular/core';
import { Routes, RouterModule } from '@angular/router';

// Component
import { LoginComponent } from './login/login.component';
import { MotDePasseOublieComponent } from './mot-de-passe-oublie/mot-de-passe-oublie.component';
import { NouveauMotDePasseComponent } from './nouveau-mot-de-passe/nouveau-mot-de-passe.component';

const routes: Routes = [
  {
    path: 'mot-de-passe-oublie',
    component: MotDePasseOublieComponent
  },
  {
    // Compte importé : mot de passe provisoire à remplacer
    path: 'nouveau-mot-de-passe',
    component: NouveauMotDePasseComponent,
    title: 'Choisir mon mot de passe | UbiFood'
  },
  {
    path: 'login',
    component: LoginComponent
  },
];

@NgModule({
  imports: [RouterModule.forChild(routes)],
  exports: [RouterModule]
})
export class AccountRoutingModule { }
