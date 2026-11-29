// File d'attente hors ligne des relevés (§130, §137) — node --test
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { isPermanentServerError, newItem, pendingCount, processQueue, type QueueItem, type SurveyPayload } from '../src/lib/queueCore.ts';

const P = (photo = false): SurveyPayload => ({
  access: 'acc', org: 'o', site: 's', intervention: 'i', category: 'brut', method: photo ? 'photo' : 'cotes',
  vals: photo ? {} : { A_HAUT: 120 }, position: null, note: null, recordedAt: '2026-11-29T10:00:00Z', hasBlob: photo, blobPath: photo ? 'o/s/acc/x.jpg' : null,
});
function server() {
  const db = new Map<string, string>();   // opId → id serveur : rejouer ne crée pas de doublon
  const uploads: string[] = [];
  let down = false, refuse = false, failUploadOnce = false;
  return {
    db, uploads,
    setDown: (v: boolean) => { down = v; }, setRefuse: (v: boolean) => { refuse = v; }, failNextUpload: () => { failUploadOnce = true; },
    deps: {
      save: async () => {},
      message: (e: unknown) => String((e as Error).message),
      isPermanent: isPermanentServerError,
      upload: async (it: QueueItem) => {
        if (down || failUploadOnce) { failUploadOnce = false; throw new Error('Failed to fetch'); }
        uploads.push(it.payload.blobPath!);
      },
      send: async (it: QueueItem) => {
        if (down) throw new Error('Failed to fetch');
        if (refuse) throw new Error('FORBIDDEN');
        if (!db.has(it.opId)) db.set(it.opId, 'srv-' + it.opId);
        return db.get(it.opId)!;
      },
    },
  };
}

test('sans réseau : tout reste « sur le téléphone », rien n’est déclaré envoyé', async () => {
  const sv = server(); sv.setDown(true);
  const q = [newItem('u', 'op1', P()), newItem('u', 'op2', P())];
  const r = await processQueue(q, 'u', sv.deps);
  assert.equal(r.sent, 0);
  assert.ok(r.stoppedOnNetwork);
  assert.deepEqual(q.map((i) => i.status), ['local', 'local']);
  assert.equal(pendingCount(q, 'u'), 2);
});

test('retour du réseau : envoi automatique, statut « envoyé » seulement après réponse', async () => {
  const sv = server(); sv.setDown(true);
  const q = [newItem('u', 'op1', P(), 1), newItem('u', 'op2', P(), 2)];
  await processQueue(q, 'u', sv.deps);
  sv.setDown(false);
  const r = await processQueue(q, 'u', sv.deps);
  assert.equal(r.sent, 2);
  assert.deepEqual(q.map((i) => i.status), ['envoye', 'envoye']);
  assert.equal(q[0].serverId, 'srv-op1');
  assert.equal(pendingCount(q, 'u'), 0);
});

test('coupures répétées puis rejeu : jamais de doublon', async () => {
  const sv = server();
  const it = newItem('u', 'op1', P());
  await processQueue([it], 'u', sv.deps);
  it.status = 'envoi';           // l'appli a été fermée avant d'enregistrer « envoyé »
  await processQueue([it], 'u', sv.deps);
  assert.equal(sv.db.size, 1);
  assert.equal(it.status, 'envoye');
});

test('photo : envoi interrompu repris, puis relevé envoyé', async () => {
  const sv = server(); sv.failNextUpload();
  const it = newItem('u', 'op1', P(true));
  assert.equal(it.photoUploaded, false);
  await processQueue([it], 'u', sv.deps);
  assert.equal(it.status, 'local');
  await processQueue([it], 'u', sv.deps);
  assert.equal(it.status, 'envoye');
  assert.equal(sv.uploads.length, 1);
});

test('refus du serveur : l’élément reste sur le téléphone, « à revoir », et la suite part', async () => {
  const sv = server(); sv.setRefuse(true);
  const a = newItem('u', 'op1', P(), 1);
  const r1 = await processQueue([a], 'u', sv.deps);
  assert.equal(a.status, 'refuse');
  assert.equal(r1.refused, 1);
  assert.match(a.lastError!, /FORBIDDEN/);
  sv.setRefuse(false);
  const b = newItem('u', 'op2', P(), 2);
  await processQueue([a, b], 'u', sv.deps);
  assert.equal(a.status, 'refuse', 'pas renvoyé en boucle, jamais effacé');
  assert.equal(b.status, 'envoye');
  assert.equal(pendingCount([a, b], 'u'), 1);
});

test('un autre utilisateur sur le même téléphone n’envoie pas les relevés du premier', async () => {
  const sv = server();
  const q = [newItem('u1', 'op1', P())];
  const r = await processQueue(q, 'u2', sv.deps);
  assert.equal(r.sent, 0);
  assert.equal(q[0].status, 'local');
});

test('classement des erreurs : réseau = on réessaie ; droits / données = refus', () => {
  assert.equal(isPermanentServerError(new Error('Failed to fetch')), false);
  assert.equal(isPermanentServerError(new Error('FORBIDDEN')), true);
  assert.equal(isPermanentServerError(new Error('INVALID_FIELD: F')), true);
  assert.equal(isPermanentServerError(new Error('new row violates row-level security policy')), true);
});
