// Lecteur de badge « clavier » (USB) branché sur un poste AZERTY sans
// verrouillage majuscule : la touche du chiffre donne « à & é " ' ( - è _ ç »
// au lieu de « 0 1 2 … 9 ». Sur un champ portant appChiffresLecteur, la touche
// physique du chiffre (KeyboardEvent.code « Digit4 ») écrit toujours le chiffre.
// Le serveur corrige aussi ces caractères (badges.corriger_azerty).
import { Directive, ElementRef, HostListener, inject } from '@angular/core';

@Directive({ selector: 'input[appChiffresLecteur]', standalone: true })
export class ChiffresLecteurDirective {
  private el = inject<ElementRef<HTMLInputElement>>(ElementRef);

  @HostListener('keydown', ['$event'])
  touche(e: KeyboardEvent): void {
    const m = /^Digit(\d)$/.exec(e.code || '');
    if (!m || /^\d$/.test(e.key) || e.ctrlKey || e.altKey || e.metaKey) return;
    e.preventDefault();
    const champ = this.el.nativeElement;
    const debut = champ.selectionStart ?? champ.value.length;
    const fin = champ.selectionEnd ?? champ.value.length;
    champ.value = champ.value.slice(0, debut) + m[1] + champ.value.slice(fin);
    champ.setSelectionRange(debut + 1, debut + 1);
    champ.dispatchEvent(new Event('input', { bubbles: true }));
  }
}

/** Même correction pour un texte déjà saisi (« ààà'é(é-__ » → « 0004252688 ») */
export function corrigerAzerty(texte: string): string {
  const table: Record<string, string> = { 'à': '0', '&': '1', 'é': '2', '"': '3', "'": '4', '(': '5', '-': '6', 'è': '7', '_': '8', 'ç': '9' };
  return /[à&é"'(è_ç]/.test(texte) ? texte.replace(/[à&é"'(\-è_ç]/g, c => table[c]) : texte;
}
