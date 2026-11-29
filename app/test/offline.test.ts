// Tests du coffre hors ligne (§115, §130 V1) — exécutés par Node (node --test).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { OfflineVault, freshnessLabel, btpOfflineStatus, type KV } from '../src/lib/offlineCore.ts';

function memKV(): KV & { raw: Map<string, unknown> } {
  const raw = new Map<string, unknown>();
  return {
    raw,
    async get(k) { return raw.get(k) === undefined ? undefined : structuredClone(raw.get(k)); },
    async put(k, v) { raw.set(k, structuredClone(v)); },
    async del(k) { raw.delete(k); },
    async keys() { return [...raw.keys()]; },
  };
}
const newKey = () => crypto.subtle.generateKey({ name: 'AES-GCM', length: 256 }, false, ['encrypt', 'decrypt']) as Promise<CryptoKey>;
const CARD = { card_number: 'BTP-SECRET-123456', expires_on: '2030-01-01', status: 'verifiee', verified_at: '2026-11-20T10:00:00Z', verification_note: null };

test('aller-retour chiffré, lié au compte', async () => {
  const key = await newKey(); const kv = memKV(); const v = new OfflineVault(kv, async () => key);
  await v.save('btp', 'user-A', CARD, 30);
  const got = await v.load<typeof CARD>('btp', 'user-A');
  assert.deepEqual(got?.data, CARD);
});

test('rien de lisible en clair dans le stockage du téléphone', async () => {
  const key = await newKey(); const kv = memKV(); const v = new OfflineVault(kv, async () => key);
  await v.save('btp', 'user-A', CARD, 30);
  const stored = JSON.stringify([...kv.raw.values()]);
  assert.ok(!stored.includes('BTP-SECRET-123456'), 'le numéro de carte ne doit pas apparaître en clair');
});

test('deux enregistrements identiques donnent deux contenus chiffrés différents', async () => {
  const key = await newKey(); const kv = memKV(); const v = new OfflineVault(kv, async () => key);
  await v.save('a', 'u', CARD, 1); const r1 = JSON.stringify(kv.raw.get('snap:a'));
  await v.save('a', 'u', CARD, 1); const r2 = JSON.stringify(kv.raw.get('snap:a'));
  assert.notEqual(r1, r2);
});

test('un autre compte sur le même téléphone ne lit rien', async () => {
  const key = await newKey(); const kv = memKV(); const v = new OfflineVault(kv, async () => key);
  await v.save('btp', 'user-A', CARD, 30);
  assert.equal(await v.load('btp', 'user-B'), null);
  assert.ok(await v.load('btp', 'user-A'), 'et la copie du compte A reste intacte');
});

test('copie modifiée : effacée et jamais affichée', async () => {
  const key = await newKey(); const kv = memKV(); const v = new OfflineVault(kv, async () => key);
  await v.save('btp', 'user-A', CARD, 30);
  const rec = kv.raw.get('snap:btp') as { ct: number[] };
  rec.ct[3] ^= 0xff; kv.raw.set('snap:btp', rec);
  assert.equal(await v.load('btp', 'user-A'), null);
  assert.equal(kv.raw.has('snap:btp'), false);
});

test('copie déplacée vers un autre nom (rejeu) : refusée', async () => {
  const key = await newKey(); const kv = memKV(); const v = new OfflineVault(kv, async () => key);
  await v.save('btp', 'user-A', CARD, 30);
  kv.raw.set('snap:sites', kv.raw.get('snap:btp'));
  assert.equal(await v.load('sites', 'user-A'), null);
});

test('clé différente (autre appareil, données réinstallées) : illisible', async () => {
  const kv = memKV();
  await new OfflineVault(kv, newKey).save('btp', 'user-A', CARD, 30);
  const other = await newKey();
  assert.equal(await new OfflineVault(kv, async () => other).load('btp', 'user-A'), null);
});

test('durée de conservation dépassée : effacée', async () => {
  const key = await newKey(); const kv = memKV(); let t = Date.UTC(2026, 10, 1);
  const v = new OfflineVault(kv, async () => key, () => t);
  await v.save('sites', 'u', { x: 1 }, 7);
  t += 6 * 86_400_000; assert.ok(await v.load('sites', 'u'), 'encore lisible à 6 jours');
  t += 2 * 86_400_000; assert.equal(await v.load('sites', 'u'), null, 'effacée après 7 jours');
  assert.equal(kv.raw.has('snap:sites'), false);
});

test('horloge du téléphone reculée de façon incohérente : copie refusée', async () => {
  const key = await newKey(); const kv = memKV(); let t = Date.UTC(2026, 10, 10);
  const v = new OfflineVault(kv, async () => key, () => t);
  await v.save('sites', 'u', { x: 1 }, 7);
  t -= 3 * 86_400_000;
  assert.equal(await v.load('sites', 'u'), null);
});

test('déconnexion : tout est effacé', async () => {
  const key = await newKey(); const kv = memKV(); const v = new OfflineVault(kv, async () => key);
  await v.save('a', 'u', 1, 1); await v.save('b', 'u', 2, 1); await kv.put('autre', 'garde');
  await v.clearAll();
  assert.deepEqual(await kv.keys(), ['autre']);
});

test('le texte de fraîcheur ne prétend jamais au temps réel', () => {
  const t = Date.UTC(2026, 10, 29, 6, 0);
  const s = freshnessLabel(t, t + 3 * 3_600_000);
  assert.match(s, /Enregistré sur ce téléphone le/);
  assert.match(s, /non actualisée/);
  assert.match(s, /il y a 3 h/);
});

test('carte BTP hors ligne : contrôle employeur ≠ vérification officielle', () => {
  const s = btpOfflineStatus(CARD, Date.UTC(2026, 10, 28), new Date(Date.UTC(2026, 10, 29)));
  assert.equal(s.tone, 'green');
  assert.match(s.label, /par votre employeur/);
  assert.match(s.label, /pas une vérification officielle/);
});

test('carte BTP expirée selon la date : signalée en rouge, même si contrôlée', () => {
  const s = btpOfflineStatus({ ...CARD, expires_on: '2026-11-01' }, Date.now(), new Date(Date.UTC(2026, 10, 29)));
  assert.equal(s.tone, 'red');
});

test('carte BTP non contrôlée : jamais présentée comme valide', () => {
  const s = btpOfflineStatus({ ...CARD, status: 'deposee', verified_at: null }, Date.now(), new Date(Date.UTC(2026, 10, 29)));
  assert.equal(s.tone, 'yellow');
  assert.match(s.label, /pas encore contrôlée/);
});
