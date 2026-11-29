/**
 * WESHA OFFLINE — coffre local chiffré (§115, §130 V1), cœur testable.
 *
 * - Chaque instantané est chiffré (AES-GCM 256, vecteur aléatoire à chaque
 *   écriture) avec une clé générée sur l'appareil et NON exportable.
 * - Il est lié au compte : un autre compte sur le même téléphone ne le lit pas.
 * - Il a une durée de conservation : passé ce délai, il est effacé.
 * - Un contenu modifié (déchiffrement impossible) est effacé, jamais affiché.
 * - Ce qui est affiché hors ligne est toujours présenté comme « enregistré
 *   le … », jamais comme une information actuelle ou officielle.
 *
 * Limite honnête : ce chiffrement protège contre la lecture des fichiers du
 * navigateur ; il ne protège pas un téléphone déverrouillé déjà compromis.
 */

export interface KV {
  get(key: string): Promise<unknown>;
  put(key: string, value: unknown): Promise<void>;
  del(key: string): Promise<void>;
  keys(): Promise<string[]>;
}

interface Sealed { v: 1; userId: string; savedAt: number; maxAgeMs: number; iv: number[]; ct: number[] }
export interface Loaded<T> { data: T; savedAt: number; ageMs: number }

const DAY = 86_400_000;
const enc = new TextEncoder();
const dec = new TextDecoder();
const PREFIX = 'snap:';

export class OfflineVault {
  private kv: KV;
  private key: () => Promise<CryptoKey>;
  private now: () => number;
  constructor(kv: KV, key: () => Promise<CryptoKey>, now: () => number = () => Date.now()) {
    this.kv = kv; this.key = key; this.now = now;
  }

  async save<T>(name: string, userId: string, data: T, maxAgeDays: number): Promise<void> {
    const iv = crypto.getRandomValues(new Uint8Array(12));
    const ct = new Uint8Array(await crypto.subtle.encrypt({ name: 'AES-GCM', iv, additionalData: enc.encode(userId + '|' + name) },
      await this.key(), enc.encode(JSON.stringify(data))));
    const rec: Sealed = { v: 1, userId, savedAt: this.now(), maxAgeMs: Math.round(maxAgeDays * DAY), iv: [...iv], ct: [...ct] };
    await this.kv.put(PREFIX + name, rec);
  }

  async load<T>(name: string, userId: string): Promise<Loaded<T> | null> {
    const rec = (await this.kv.get(PREFIX + name)) as Sealed | undefined;
    if (!rec || rec.v !== 1) return null;
    if (rec.userId !== userId) return null; // autre compte : on ne lit pas, on n'efface pas
    const age = this.now() - rec.savedAt;
    if (age > rec.maxAgeMs || age < -5 * 60_000) { // trop ancien, ou horloge incohérente
      await this.kv.del(PREFIX + name);
      return null;
    }
    try {
      const pt = await crypto.subtle.decrypt({ name: 'AES-GCM', iv: new Uint8Array(rec.iv), additionalData: enc.encode(userId + '|' + name) },
        await this.key(), new Uint8Array(rec.ct));
      return { data: JSON.parse(dec.decode(pt)) as T, savedAt: rec.savedAt, ageMs: age };
    } catch {
      await this.kv.del(PREFIX + name); // modifié ou illisible : effacé, jamais affiché
      return null;
    }
  }

  async purgeExpired(): Promise<number> {
    let n = 0;
    for (const k of await this.kv.keys()) {
      if (!k.startsWith(PREFIX)) continue;
      const rec = (await this.kv.get(k)) as Sealed | undefined;
      if (!rec || this.now() - rec.savedAt > rec.maxAgeMs) { await this.kv.del(k); n++; }
    }
    return n;
  }

  async clearAll(): Promise<void> {
    for (const k of await this.kv.keys()) if (k.startsWith(PREFIX)) await this.kv.del(k);
  }
}

/** Texte de fraîcheur : toujours « enregistré le », jamais « en temps réel ». */
export function freshnessLabel(savedAt: number, now = Date.now()): string {
  const d = new Date(savedAt);
  const when = d.toLocaleDateString('fr-FR', { timeZone: 'Europe/Paris' }) + ' à '
    + d.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit', timeZone: 'Europe/Paris' });
  const mins = Math.round((now - savedAt) / 60_000);
  const ago = mins < 60 ? `il y a ${Math.max(mins, 0)} min` : mins < 1440 ? `il y a ${Math.round(mins / 60)} h` : `il y a ${Math.round(mins / 1440)} j`;
  return `Enregistré sur ce téléphone le ${when} (${ago}). Information non actualisée.`;
}

export interface OfflineBtpCard { card_number: string; expires_on: string | null; status: string; verified_at: string | null; verification_note: string | null }

/**
 * État lisible d'une carte BTP hors ligne. Distingue :
 * la validité selon la date, le dernier contrôle connu (par l'employeur,
 * pas une vérification officielle), et le fait que l'information est locale.
 */
export function btpOfflineStatus(c: OfflineBtpCard, savedAt: number, today = new Date()): { label: string; tone: 'green' | 'yellow' | 'red' } {
  const day = today.toISOString().slice(0, 10);
  if (c.expires_on && c.expires_on < day) return { label: 'Carte expirée selon la date enregistrée', tone: 'red' };
  if (c.status === 'verifiee' && c.verified_at) {
    return {
      label: `Dernier contrôle connu : par votre employeur le ${new Date(c.verified_at).toLocaleDateString('fr-FR', { timeZone: 'Europe/Paris' })}`
        + ` — pas une vérification officielle en temps réel (copie du ${new Date(savedAt).toLocaleDateString('fr-FR', { timeZone: 'Europe/Paris' })})`,
      tone: 'green',
    };
  }
  return { label: 'Carte enregistrée, pas encore contrôlée', tone: 'yellow' };
}
