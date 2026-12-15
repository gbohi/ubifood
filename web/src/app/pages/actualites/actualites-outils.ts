// Petits outils partagés par les écrans des actualités
export function messageErreur(e: any, defaut: string): string {
  if (typeof e === 'string') return e;
  const d = e?.error;
  if (typeof d === 'string') return d;
  return d?.detail || (d && typeof d === 'object' ? (Object.values(d).flat()[0] as string) : null) || defaut;
}

const COULEURS = ['#0F3A6E', '#3EC970', '#F7B84B', '#2F80ED', '#7B61FF', '#F06548', '#14B8A6', '#B26A00'];
export function couleurAuteur(id: number): string { return COULEURS[Math.abs(id) % COULEURS.length]; }

/** Aperçu sans mise en forme (« **gras** » → « gras »), une seule ligne */
export function texteBrut(t: string): string { return (t || '').replace(/\*\*/g, '').replace(/\s+/g, ' ').trim(); }

/** Texte → HTML sûr : échappé, liens cliquables, **gras**, retours à la ligne */
export function texteRiche(t: string): string {
  const e = (t || '').replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
  return e
    .replace(/\*\*([^*\n]+)\*\*/g, '<b>$1</b>')
    .replace(/(https?:\/\/[^\s<]+)/g, '<a href="$1" target="_blank" rel="noopener noreferrer">$1</a>')
    .replace(/\n/g, '<br>');
}
