/**
 * WESHA STUDIO — relevés d'ébrasements (cahier Phase 1, §14 à §25, §32-33).
 * Logique pure, testable, sans réseau ni base.
 *
 * Règles non négociables :
 * - la mesure brute n'est JAMAIS modifiée : toute correction produit une
 *   valeur séparée (brute, correction, calculée, validée) ;
 * - la correction de position (saillie / à ras / retrait) s'applique
 *   EXCLUSIVEMENT à A_HAUT, A_BAS, B_HAUT, B_BAS, mesurés au mur brut ;
 * - C et Y (recouvrement) viennent du client, jamais corrigés ;
 * - D et E sous la préférence d'entreprise = vigilance + validation, jamais
 *   corrigés automatiquement ;
 * - F n'est que PROPOSÉ (PL_HAUT + G) si l'entreprise l'a activé ;
 * - rien n'est inventé : une valeur absente reste absente.
 */

export type Position = 'saillie' | 'ras' | 'retrait';
export const POSITION_LABEL: Record<Position, string> = { saillie: 'En saillie', ras: 'À ras', retrait: 'En retrait' };

/** Champs relevés par le technicien (catégorie A). */
export const RAW_FIELDS = ['A_HAUT', 'A_BAS', 'B_HAUT', 'B_BAS', 'D_HAUT', 'D_BAS', 'E_HAUT', 'E_BAS', 'PL_HAUT', 'PL_LARG', 'DECAISSE'] as const;
/** Exigences et choix du client (catégorie B). */
export const CLIENT_FIELDS = ['C_HAUT', 'C_BAS', 'Y_HAUT', 'Y_BAS', 'G', 'G_GAUCHE', 'G_DROIT'] as const;
/** Paramètres internes de la macro (catégorie D) : responsable technique seulement. */
export const INTERNAL_FIELDS = ['DELTA_D1', 'DELTA_E1', 'I', 'J', 'K', 'L', 'M', 'TD', 'TE', 'DIJ', 'POSU', 'D_OB', 'L_OB'] as const;
/** Paramètres corrigés par la position de l'ébrasement. */
export const POSITION_CORRECTED = ['A_HAUT', 'A_BAS', 'B_HAUT', 'B_BAS'] as const;

/** Ordre exact des paramètres de la macro Profirst (§33). REF puis ETAGE, jamais inversés. */
export const PROFIRST_ORDER = ['REF', 'ETAGE', 'A_HAUT', 'A_BAS', 'B_HAUT', 'B_BAS', 'C_HAUT', 'C_BAS', 'Y_HAUT', 'Y_BAS',
  'D_HAUT', 'D_BAS', 'E_HAUT', 'E_BAS', 'DELTA_D1', 'DELTA_E1', 'F', 'DECAISSE', 'G', 'PL_HAUT', 'PL_LARG',
  'I', 'J', 'K', 'L', 'M', 'TD', 'TE', 'DIJ', 'POSU', 'D_OB', 'L_OB'] as const;

export type Values = Partial<Record<string, number | null>>;

/** Réglages de l'entreprise, modifiables par chantier. Valeurs de H-Creation par défaut. */
export interface Settings {
  corrections: Record<Position, number>;   // mm
  fixingPreferenceMm: number;              // préférence D / E (pas une règle)
  highLowToleranceMm: number;              // écart haut / bas qui déclenche une vérification
  proposeFFromPlAndG: boolean;             // F = PL_HAUT + G proposé, à valider
}
export const HCREATION_DEFAULTS: Settings = {
  corrections: { saillie: 25, ras: 0, retrait: -10 },
  fixingPreferenceMm: 30,
  highLowToleranceMm: 10,
  proposeFFromPlAndG: true,
};

export interface PreparedValue {
  param: string;
  raw: number | null;          // A — telle que mesurée
  correction: number | null;   // seulement pour A_* et B_*
  computed: number | null;     // C — proposée par le calcul
  validated: number | null;    // C — décidée par le responsable
  source: 'terrain' | 'client' | 'calcul' | 'interne' | 'absent';
}

export type FlagLevel = 'vigilance' | 'a_verifier' | 'manquant';
export interface Flag { param: string; level: FlagLevel; message: string }

const isNum = (v: unknown): v is number => typeof v === 'number' && Number.isFinite(v);
const round = (n: number) => Math.round(n * 1000) / 1000;

/** Prépare toutes les valeurs, sans jamais toucher aux mesures brutes. */
export function prepare(raw: Values, client: Values, internal: Values, validated: Values,
  position: Position | null, s: Settings = HCREATION_DEFAULTS): PreparedValue[] {
  const out: PreparedValue[] = [];
  for (const p of RAW_FIELDS) {
    const r = isNum(raw[p]) ? raw[p]! : null;
    const corrected = (POSITION_CORRECTED as readonly string[]).includes(p);
    const corr = corrected && position ? s.corrections[position] : null;
    const computed = r == null ? null : corrected ? (position ? round(r + corr!) : null) : r;
    out.push({ param: p, raw: r, correction: corr, computed, validated: isNum(validated[p]) ? validated[p]! : null, source: r == null ? 'absent' : 'terrain' });
  }
  for (const p of CLIENT_FIELDS) {
    const c = isNum(client[p]) ? client[p]! : null;
    out.push({ param: p, raw: null, correction: null, computed: c, validated: isNum(validated[p]) ? validated[p]! : null, source: c == null ? 'absent' : 'client' });
  }
  // F : proposé seulement, jamais imposé
  const pl = isNum(raw.PL_HAUT) ? raw.PL_HAUT : null, g = isNum(client.G) ? client.G : null;
  out.push({ param: 'F', raw: null, correction: null,
    computed: s.proposeFFromPlAndG && pl != null && g != null ? round(pl + g) : null,
    validated: isNum(validated.F) ? validated.F! : null, source: s.proposeFFromPlAndG && pl != null && g != null ? 'calcul' : 'absent' });
  for (const p of INTERNAL_FIELDS) {
    const v = isNum(internal[p]) ? internal[p]! : null;
    out.push({ param: p, raw: null, correction: null, computed: v, validated: isNum(validated[p]) ? validated[p]! : null, source: v == null ? 'absent' : 'interne' });
  }
  return out;
}

/** Contrôles : signale, ne corrige jamais. */
export function check(raw: Values, _client: Values, position: Position | null, s: Settings = HCREATION_DEFAULTS): Flag[] {
  const f: Flag[] = [];
  for (const p of ['A_HAUT', 'A_BAS', 'B_HAUT', 'B_BAS', 'PL_HAUT', 'PL_LARG'] as const) {
    if (!isNum(raw[p])) f.push({ param: p, level: 'manquant', message: `${p} n’est pas relevé` });
  }
  if (!position) f.push({ param: 'POSITION', level: 'manquant', message: 'Position de l’ébrasement non renseignée : A et B ne peuvent pas être préparés' });
  for (const p of ['D_HAUT', 'D_BAS', 'E_HAUT', 'E_BAS'] as const) {
    const v = raw[p];
    if (isNum(v) && v < s.fixingPreferenceMm) {
      f.push({ param: p, level: 'vigilance', message: `${p} = ${v} mm, sous la préférence de ${s.fixingPreferenceMm} mm : à valider par le responsable technique` });
    }
  }
  for (const [h, b] of [['A_HAUT', 'A_BAS'], ['B_HAUT', 'B_BAS'], ['D_HAUT', 'D_BAS'], ['E_HAUT', 'E_BAS']] as const) {
    const vh = raw[h], vb = raw[b];
    if (isNum(vh) && isNum(vb) && Math.abs(vh - vb) > s.highLowToleranceMm) {
      f.push({ param: h.slice(0, 1), level: 'a_verifier', message: `Écart de ${round(Math.abs(vh - vb))} mm entre ${h} et ${b} : à vérifier (mur hors d’aplomb ou erreur de saisie ?)` });
    }
  }
  for (const p of RAW_FIELDS) {
    const v = raw[p];
    if (isNum(v) && v < 0 && p !== 'DECAISSE') f.push({ param: p, level: 'a_verifier', message: `${p} est négatif : à vérifier` });
  }
  return f;
}

/** Valeur transmise à Profirst : validée si elle existe, sinon rien (jamais une valeur non validée en silence). */
export function profirstValue(p: PreparedValue | undefined): number | null {
  return p?.validated ?? null;
}

export interface ProfirstSheet { header: string[]; row: string[]; missing: string[] }

/**
 * Fiche de paramètres Profirst, dans l'ordre exact du §33.
 * Seules les valeurs VALIDÉES sont reprises ; les autres restent vides et
 * sont listées comme manquantes. Le format de l'import Profirst n'est pas
 * connu : ce CSV est une aide à la saisie, à confirmer avec H-Creation.
 */
export function profirstSheet(ref: string, etage: string, prepared: PreparedValue[], decimal: ',' | '.' = ','): ProfirstSheet {
  const byParam = new Map(prepared.map((p) => [p.param, p]));
  const missing: string[] = [];
  const fmt = (n: number) => String(n).replace('.', decimal);
  const row = PROFIRST_ORDER.map((k) => {
    if (k === 'REF') return ref;
    if (k === 'ETAGE') return etage;
    const v = profirstValue(byParam.get(k));
    if (v == null) { missing.push(k); return ''; }
    return fmt(v);
  });
  return { header: [...PROFIRST_ORDER], row, missing };
}

export function toCsv(sheet: ProfirstSheet, sep = ';'): string {
  const esc = (s: string) => (/[;"\n,]/.test(s) && s !== '' && sep === ';' && !/^-?\d+(,\d+)?$/.test(s) ? `"${s.replace(/"/g, '""')}"` : s);
  return [sheet.header.join(sep), sheet.row.map(esc).join(sep)].join('\n') + '\n';
}

// ---------------------------------------------------------------------
// Relevé terrain (§135) : libellés courts, ordre de saisie, fusion des
// versions, lecture d'une dictée. Toujours sans rien inventer.
// ---------------------------------------------------------------------

/**
 * Libellés courts. D'après la fiche de relevé de H-Creation (vue de dessus) :
 * A = montant gauche (retour C), B = montant droit (retour Y), PL entre les deux.
 * « Gauche » s'entend sur le schéma ; le point de vue (palier ou gaine) reste à confirmer.
 */
export const FIELD_LABEL: Record<string, string> = {
  A_HAUT: 'A haut', A_BAS: 'A bas', B_HAUT: 'B haut', B_BAS: 'B bas',
  D_HAUT: 'D haut', D_BAS: 'D bas', E_HAUT: 'E haut', E_BAS: 'E bas',
  PL_HAUT: 'Passage libre — hauteur', PL_LARG: 'Passage libre — largeur', DECAISSE: 'Décaissé',
  C_HAUT: 'C haut', C_BAS: 'C bas', Y_HAUT: 'Y haut', Y_BAS: 'Y bas', G: 'G', G_GAUCHE: 'G gauche', G_DROIT: 'G droit', F: 'F',
};

/** Prochaine cote à proposer : la première non saisie, après la cote courante. */
export function nextField(current: string | null, filled: Values, order: readonly string[] = RAW_FIELDS): string | null {
  const start = current ? order.indexOf(current) + 1 : 0;
  for (let n = 0; n < order.length; n++) {
    const k = order[(start + n) % order.length];
    if (!isNum(filled[k])) return k;
  }
  return null;
}

export interface EntryLike { category: string; version: number; vals: Values; position?: string | null; created_at?: string }
export interface Merged { brut: Values; client: Values; valide: Values; interne: Values; position: Position | null }

/** Valeur actuelle de chaque paramètre = la plus récente version qui le contient. Les anciennes versions restent intactes. */
export function mergeLatest(entries: EntryLike[]): Merged {
  const out: Merged = { brut: {}, client: {}, valide: {}, interne: {}, position: null };
  const sorted = [...entries].sort((a, b) => a.version - b.version);
  for (const e of sorted) {
    const bucket = (out as unknown as Record<string, Values>)[e.category];
    if (!bucket) continue;
    for (const [k, v] of Object.entries(e.vals ?? {})) if (isNum(v)) bucket[k] = v;
    if (e.category === 'brut' && e.position && ['saillie', 'ras', 'retrait'].includes(e.position)) out.position = e.position as Position;
  }
  return out;
}

/**
 * Lecture d'une dictée : on n'accepte qu'UN nombre écrit en chiffres
 * (ex. « 120 », « moins 3 », « 2,5 »). Sinon null : on ne devine jamais.
 */
export function parseSpokenNumber(text: string): number | null {
  const t = text.trim().toLowerCase().replace(/millim[eè]tres?|mm/g, '').replace(/\s+/g, ' ').trim();
  const m = /^(moins |-\s?)?(\d+(?:[.,]\d+)?)$/.exec(t.replace(/(\d)\s(?=\d{3}\b)/g, '$1'));
  if (!m) return null;
  const n = Number(m[2].replace(',', '.'));
  if (!Number.isFinite(n)) return null;
  return m[1] ? -n : n;
}

/** Saisie au clavier : « 12,5 », « -3 ». Refuse le reste. */
export function parseTyped(text: string): number | null {
  const t = text.trim().replace(',', '.');
  if (!/^-?\d+(\.\d+)?$/.test(t)) return null;
  const n = Number(t);
  return Number.isFinite(n) && Math.abs(n) <= 100000 ? n : null;
}

/** Plusieurs accès dans un seul CSV (un en-tête, une ligne par accès). */
export function toCsvMany(sheets: ProfirstSheet[], sep = ';'): string {
  if (!sheets.length) return '';
  const lines = toCsv(sheets[0], sep).trim().split('\n');
  for (const s of sheets.slice(1)) lines.push(toCsv(s, sep).trim().split('\n')[1]);
  return lines.join('\n') + '\n';
}

// ---------------------------------------------------------------------
// Conflits et état des portes (Phase 1 §9, §66-67)
// ---------------------------------------------------------------------

export interface Conflict { param: string; values: { value: number; author: string; version: number }[] }

/**
 * Deux personnes différentes ont relevé des valeurs différentes pour la même
 * cote : on garde tout, on signale, le bureau tranche. Une personne qui
 * corrige sa propre mesure n'est pas un conflit.
 */
export function conflicts(entries: (EntryLike & { author?: string | null })[], category = 'brut'): Conflict[] {
  const byParam = new Map<string, { value: number; author: string; version: number }[]>();
  for (const e of entries) {
    if (e.category !== category) continue;
    for (const [k, v] of Object.entries(e.vals ?? {})) {
      if (!isNum(v)) continue;
      const list = byParam.get(k) ?? [];
      list.push({ value: v, author: e.author ?? '?', version: e.version });
      byParam.set(k, list);
    }
  }
  const out: Conflict[] = [];
  for (const [param, list] of byParam) {
    // dernière valeur de chaque personne
    const last = new Map<string, { value: number; author: string; version: number }>();
    for (const x of [...list].sort((a, b) => a.version - b.version)) last.set(x.author, x);
    const vals = [...last.values()];
    if (vals.length > 1 && new Set(vals.map((x) => x.value)).size > 1) out.push({ param, values: vals.sort((a, b) => a.version - b.version) });
  }
  return out.sort((a, b) => a.param.localeCompare(b.param));
}

export type DoorState = 'a_relever' | 'sur_telephone' | 'releve' | 'valide';
export const DOOR_STATE_LABEL: Record<DoorState, string> = {
  a_relever: '○ À relever', sur_telephone: '📱 Sur le téléphone', releve: '● Relevé', valide: '✔ Validé',
};

/** État d'une porte : le plus avancé l'emporte ; ce qui n'est que sur le téléphone est dit comme tel. */
export function doorState(categories: string[], pendingOnPhone: boolean): DoorState {
  if (categories.includes('valide')) return 'valide';
  if (categories.includes('brut')) return 'releve';
  if (pendingOnPhone) return 'sur_telephone';
  return 'a_relever';
}

// ---------------------------------------------------------------------
// Tableau de relevé (une ligne par porte, comme la fiche papier)
// ---------------------------------------------------------------------

/** Colonnes du tableau, dans l'ordre de la fiche de relevé. */
export const TABLE_COLUMNS = ['A_HAUT', 'A_BAS', 'B_HAUT', 'B_BAS', 'D_HAUT', 'D_BAS', 'E_HAUT', 'E_BAS', 'PL_HAUT', 'PL_LARG', 'DECAISSE'] as const;
export const COLUMN_SHORT: Record<string, string> = {
  A_HAUT: 'A haut', A_BAS: 'A bas', B_HAUT: 'B haut', B_BAS: 'B bas', D_HAUT: 'D haut', D_BAS: 'D bas',
  E_HAUT: 'E haut', E_BAS: 'E bas', PL_HAUT: 'PL haut', PL_LARG: 'PL larg.', DECAISSE: 'Décaissé',
};

export type RowEdits = Record<string, Record<string, string>>; // accès → cote → texte saisi

/**
 * Ce qu'il faut envoyer : pour chaque porte, seulement les cotes saisies ou
 * changées (texte valide et différent de la valeur actuelle). Les cases vides
 * ne sont jamais envoyées : rien n'est effacé, rien n'est inventé.
 */
export function rowsToSend(current: Record<string, Values>, edits: RowEdits): { access: string; vals: Record<string, number>; invalid: string[] }[] {
  const out: { access: string; vals: Record<string, number>; invalid: string[] }[] = [];
  for (const [access, cells] of Object.entries(edits)) {
    const vals: Record<string, number> = {};
    const invalid: string[] = [];
    for (const [k, txt] of Object.entries(cells)) {
      if (!txt.trim()) continue;
      const n = parseTyped(txt);
      if (n == null) { invalid.push(k); continue; }
      if (current[access]?.[k] !== n) vals[k] = n;
    }
    if (Object.keys(vals).length || invalid.length) out.push({ access, vals, invalid });
  }
  return out;
}
