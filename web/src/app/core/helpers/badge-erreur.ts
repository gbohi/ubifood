/**
 * Type d'une erreur de badge renvoyée par le serveur. L'ErrorInterceptor ne transmet
 * que le texte du message : le type est reconnu d'après ce texte.
 */
export type CodeBadge = 'badge_perdu' | 'badge_inconnu' | 'badge_obligatoire' | 'compte_inactif';

export function codeErreurBadge(e: unknown): CodeBadge | null {
  const code = (e as any)?.error?.code;
  if (code) return code;
  const t = typeof e === 'string' ? e : '';
  if (/déclaré perdu/i.test(t)) return 'badge_perdu';
  if (/^Badge .*non enregistré/i.test(t)) return 'badge_inconnu';
  if (/badge d'accès est obligatoire/i.test(t)) return 'badge_obligatoire';
  if (/est désactivé/i.test(t)) return 'compte_inactif';
  return null;
}
