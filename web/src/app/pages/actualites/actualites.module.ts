import { NgModule } from '@angular/core';
import { CommonModule } from '@angular/common';
import { FormsModule } from '@angular/forms';
import { RouterModule, Routes } from '@angular/router';
import { SharedModule } from 'src/app/shared/shared.module';
import { RoleGuard } from 'src/app/core/guards/role.guard';
import { ACCES_ACTUALITES, ADMINS } from 'src/app/core/helpers/roles';
import { FilActualitesComponent } from './fil-actualites.component';
import { ModerationActualitesComponent } from './moderation-actualites.component';
import { ParametresActualitesComponent } from './parametres-actualites.component';
import { CarteActualiteComponent } from './carte-actualite.component';
import { EditeurActualiteComponent } from './editeur-actualite.component';

/** Actualités (fil, modération, réglages). Styles : assets/scss/pages/_actualites.scss */
const routes: Routes = [
  { path: '', component: FilActualitesComponent, canActivate: [RoleGuard], data: { roles: ACCES_ACTUALITES }, title: 'Actualités | UbiFood' },
  { path: 'moderation', component: ModerationActualitesComponent, canActivate: [RoleGuard], data: { roles: ACCES_ACTUALITES }, title: 'Modération des actualités | UbiFood' },
  { path: 'parametres', component: ParametresActualitesComponent, canActivate: [RoleGuard], data: { roles: ADMINS }, title: 'Réglages des actualités | UbiFood' },
];

@NgModule({
  declarations: [FilActualitesComponent, ModerationActualitesComponent, ParametresActualitesComponent],
  imports: [CommonModule, FormsModule, SharedModule, RouterModule.forChild(routes), CarteActualiteComponent, EditeurActualiteComponent],
})
export class ActualitesModule { }
