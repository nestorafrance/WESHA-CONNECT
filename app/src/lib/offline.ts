import { OfflineVault, type KV } from './offlineCore';
import { supabase } from './supabase';

/**
 * Stockage IndexedDB du coffre hors ligne et synchronisation (§115, §130 V1).
 * Ce qui est copié sur le téléphone : la carte BTP (références, état, dernier
 * contrôle) et les informations d'accès des chantiers des 3 prochains jours.
 * Ce qui n'est JAMAIS copié : codes d'accès, pièces d'identité, fichiers
 * des cartes, justificatifs, données d'autres entreprises.
 */

const DB = 'wesha-offline';
function openDb(): Promise<IDBDatabase> {
  return new Promise((resolve, reject) => {
    const r = indexedDB.open(DB, 1);
    r.onupgradeneeded = () => { r.result.createObjectStore('kv'); r.result.createObjectStore('keys'); };
    r.onsuccess = () => resolve(r.result);
    r.onerror = () => reject(r.error);
  });
}
function tx<T>(store: string, mode: IDBTransactionMode, fn: (s: IDBObjectStore) => IDBRequest<T>): Promise<T> {
  return openDb().then((db) => new Promise<T>((resolve, reject) => {
    const req = fn(db.transaction(store, mode).objectStore(store));
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  }));
}
const idbKV: KV = {
  get: (k) => tx('kv', 'readonly', (s) => s.get(k)),
  put: async (k, v) => { await tx('kv', 'readwrite', (s) => s.put(v, k)); },
  del: async (k) => { await tx('kv', 'readwrite', (s) => s.delete(k)); },
  keys: async () => (await tx('kv', 'readonly', (s) => s.getAllKeys())).map(String),
};

// Clé AES générée sur l'appareil, non exportable, conservée par le navigateur
let keyPromise: Promise<CryptoKey> | null = null;
export function deviceKey(): Promise<CryptoKey> {
  keyPromise ??= (async () => {
    const existing = (await tx('keys', 'readonly', (s) => s.get('main'))) as CryptoKey | undefined;
    if (existing) return existing;
    const k = await crypto.subtle.generateKey({ name: 'AES-GCM', length: 256 }, false, ['encrypt', 'decrypt']);
    await tx('keys', 'readwrite', (s) => s.put(k, 'main'));
    return k;
  })();
  return keyPromise;
}

export const vault = new OfflineVault(idbKV, deviceKey);

export interface OfflineSite {
  id: string; name: string; address: string | null; postal_code: string | null; city: string | null;
  latitude: number | null; longitude: number | null; access_notes: string | null; parking_notes: string | null;
  delivery_notes: string | null; hours: string | null; amenities: string | null; safety_notes: string | null; contacts: string | null;
}
export interface OfflineMission { id: string; title: string; site_id: string; date: string | null; start_time: string | null; status: string; kind?: string }

const SITE_COLS = 'id, name, address, postal_code, city, latitude, longitude, access_notes, parking_notes, delivery_notes, hours, amenities, safety_notes, contacts';

let lastSync = 0;
/** Copie locale, au plus toutes les 5 minutes, seulement en ligne. */
export async function syncOffline(userId: string, force = false): Promise<void> {
  if (!navigator.onLine || (!force && Date.now() - lastSync < 5 * 60_000)) return;
  lastSync = Date.now();
  try {
    const cards = await supabase.from('btp_cards').select('card_number, expires_on, status, verified_at, verification_note')
      .eq('holder_id', userId).neq('status', 'remplacee');
    if (!cards.error) await vault.save('btp', userId, cards.data ?? [], 30);

    const today = new Date().toISOString().slice(0, 10);
    const until = new Date(Date.now() + 3 * 86_400_000).toISOString().slice(0, 10);
    const ints = await supabase.from('interventions').select('id, title, site_id, date_planned, date_confirmed, start_time, status, kind')
      .gte('date_planned', today).lte('date_planned', until).not('status', 'in', '(termine,receptionne)').limit(30);
    if (ints.error) return;
    const missions: OfflineMission[] = (ints.data ?? []).map((i) => ({
      id: i.id, title: i.title, site_id: i.site_id, date: i.date_confirmed ?? i.date_planned, start_time: i.start_time, status: i.status, kind: i.kind,
    }));
    const siteIds = [...new Set(missions.map((m) => m.site_id))];
    const sites = siteIds.length ? await supabase.from('sites').select(SITE_COLS).in('id', siteIds) : { data: [], error: null };
    if (sites.error) return;
    await vault.save('missions', userId, { missions, sites: sites.data as OfflineSite[] }, 7);
    // §137 : relevés des prochains jours préchargés (ascenseurs, niveaux, portes) pour travailler sans réseau
    const { loadSurveyContext } = await import('./surveyData');
    for (const i of (ints.data ?? []).filter((x) => x.kind === 'releve').slice(0, 10)) {
      try { await loadSurveyContext(i.id, userId); } catch { /* pas d'accès ou réseau perdu : on passe */ }
    }
    await vault.purgeExpired();
  } catch { /* réseau perdu en cours de route : on garde la copie précédente */ }
}

export async function clearOffline(): Promise<void> {
  try { await vault.clearAll(); } catch { /* rien à effacer */ }
}
