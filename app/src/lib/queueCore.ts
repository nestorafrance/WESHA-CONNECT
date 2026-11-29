/**
 * File d'attente hors ligne (§130, §137) — logique pure, testable.
 *
 * Règles :
 * - tout est d'abord enregistré sur l'appareil ;
 * - un envoi interrompu est repris ; un rejeu ne crée pas de doublon
 *   (identifiant d'opération fixe côté serveur, chemin de photo fixe) ;
 * - un refus du serveur n'efface JAMAIS l'élément : il reste « à revoir » ;
 * - on n'affiche « envoyé » qu'après la réponse du serveur.
 */

export type QueueStatus = 'local' | 'envoi' | 'envoye' | 'refuse';
export const QUEUE_LABEL: Record<QueueStatus, string> = {
  local: 'Sur le téléphone — pas encore envoyé',
  envoi: 'Envoi en cours…',
  envoye: 'Envoyé au bureau',
  refuse: 'Refusé par le serveur — à revoir',
};
export const QUEUE_ICON: Record<QueueStatus, string> = { local: '📱', envoi: '⏳', envoye: '✅', refuse: '⚠️' };

export interface SurveyPayload {
  access: string; org: string; site: string; intervention: string | null;
  category: 'brut'; method: 'cotes' | 'photo' | 'dessin';
  vals: Record<string, number>; position: string | null; note: string | null; recordedAt: string;
  hasBlob: boolean; blobPath: string | null;   // chemin prévu dans le stockage, fixé à la création
}
export interface QueueItem {
  opId: string; userId: string; createdAt: number; status: QueueStatus;
  attempts: number; lastError: string | null; photoUploaded: boolean; serverId: string | null;
  payload: SurveyPayload;
}

export interface Deps {
  upload: (item: QueueItem) => Promise<void>;            // dépose la photo (doit accepter « déjà déposée »)
  send: (item: QueueItem) => Promise<string>;            // appelle record_survey, renvoie l'id serveur
  isPermanent: (e: unknown) => boolean;                  // refus définitif (droits, données invalides)
  save: (item: QueueItem) => Promise<void>;              // réécrit l'élément sur l'appareil
  message: (e: unknown) => string;
}

export function newItem(userId: string, opId: string, payload: SurveyPayload, now = Date.now()): QueueItem {
  return { opId, userId, createdAt: now, status: 'local', attempts: 0, lastError: null, photoUploaded: !payload.hasBlob, serverId: null, payload };
}

/** Envoie, dans l'ordre, les éléments de CET utilisateur qui ne sont pas encore partis. S'arrête à la première coupure réseau. */
export async function processQueue(items: QueueItem[], userId: string, d: Deps): Promise<{ sent: number; refused: number; stoppedOnNetwork: boolean }> {
  let sent = 0, refused = 0;
  const todo = items.filter((i) => i.userId === userId && (i.status === 'local' || i.status === 'envoi')).sort((a, b) => a.createdAt - b.createdAt);
  for (const it of todo) {
    it.status = 'envoi'; it.attempts += 1;
    await d.save(it);
    try {
      if (!it.photoUploaded) { await d.upload(it); it.photoUploaded = true; await d.save(it); }
      it.serverId = await d.send(it);
      it.status = 'envoye'; it.lastError = null;
      await d.save(it);
      sent++;
    } catch (e) {
      it.lastError = d.message(e);
      if (d.isPermanent(e)) { it.status = 'refuse'; refused++; await d.save(it); continue; }
      it.status = 'local';
      await d.save(it);
      return { sent, refused, stoppedOnNetwork: true };
    }
  }
  return { sent, refused, stoppedOnNetwork: false };
}

export function pendingCount(items: QueueItem[], userId: string): number {
  return items.filter((i) => i.userId === userId && i.status !== 'envoye').length;
}

/** Refus définitif : erreurs de droits ou de données renvoyées par nos fonctions serveur. */
export function isPermanentServerError(e: unknown): boolean {
  const m = String((e as { message?: string })?.message ?? e ?? '');
  return /FORBIDDEN|INVALID_|EMPTY_SURVEY|permission denied|row-level security/i.test(m);
}
