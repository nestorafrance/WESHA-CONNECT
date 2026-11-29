// Tests du moteur de relevé d'ébrasements (cahier Phase 1 §14-25, §33) — node --test
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { prepare, check, profirstSheet, toCsv, HCREATION_DEFAULTS, PROFIRST_ORDER, type Values } from '../src/lib/ebrasementCore.ts';

const RAW: Values = { A_HAUT: 120, A_BAS: 118, B_HAUT: 95, B_BAS: 96, D_HAUT: 30, D_BAS: 30, E_HAUT: 30, E_BAS: 30, PL_HAUT: 2100, PL_LARG: 900, DECAISSE: -3 };
const CLIENT: Values = { C_HAUT: 58, C_BAS: 58, Y_HAUT: 200, Y_BAS: 200, G: 200 };
const get = (arr: ReturnType<typeof prepare>, p: string) => arr.find((x) => x.param === p)!;

test('exemple du cahier : A_HAUT 120 brut, saillie +25 → 145 préparé, brute conservée', () => {
  const p = prepare(RAW, CLIENT, {}, {}, 'saillie');
  const a = get(p, 'A_HAUT');
  assert.equal(a.raw, 120);
  assert.equal(a.correction, 25);
  assert.equal(a.computed, 145);
  assert.equal(a.validated, null, 'jamais validé automatiquement');
});

test('la mesure brute d’entrée n’est jamais modifiée', () => {
  const copy = structuredClone(RAW);
  prepare(RAW, CLIENT, {}, {}, 'retrait');
  assert.deepEqual(RAW, copy);
});

test('à ras : correction 0 ; retrait : −10', () => {
  assert.equal(get(prepare(RAW, CLIENT, {}, {}, 'ras'), 'B_HAUT').computed, 95);
  assert.equal(get(prepare(RAW, CLIENT, {}, {}, 'retrait'), 'B_BAS').computed, 86);
});

test('la correction ne touche QUE A et B (pas C, Y, D, E, DECAISSE)', () => {
  const p = prepare(RAW, CLIENT, {}, {}, 'saillie');
  assert.equal(get(p, 'C_HAUT').computed, 58);
  assert.equal(get(p, 'Y_HAUT').computed, 200);
  assert.equal(get(p, 'D_HAUT').computed, 30);
  assert.equal(get(p, 'E_BAS').computed, 30);
  assert.equal(get(p, 'DECAISSE').computed, -3);
  for (const k of ['C_HAUT', 'D_HAUT', 'DECAISSE']) assert.equal(get(p, k).correction, null);
});

test('sans position, A et B ne sont pas préparés (rien d’inventé)', () => {
  const p = prepare(RAW, CLIENT, {}, {}, null);
  assert.equal(get(p, 'A_HAUT').computed, null);
  assert.equal(get(p, 'A_HAUT').raw, 120);
  assert.ok(check(RAW, CLIENT, null).some((f) => f.param === 'POSITION'));
});

test('corrections modifiables par chantier', () => {
  const s = { ...HCREATION_DEFAULTS, corrections: { saillie: 20, ras: 0, retrait: -15 } };
  assert.equal(get(prepare(RAW, CLIENT, {}, {}, 'saillie', s), 'A_HAUT').computed, 140);
});

test('F proposé = PL_HAUT + G (2100 + 200 = 2300), seulement si activé, jamais validé', () => {
  const p = prepare(RAW, CLIENT, {}, {}, 'ras');
  assert.equal(get(p, 'F').computed, 2300);
  assert.equal(get(p, 'F').validated, null);
  const off = prepare(RAW, CLIENT, {}, {}, 'ras', { ...HCREATION_DEFAULTS, proposeFFromPlAndG: false });
  assert.equal(get(off, 'F').computed, null);
});

test('D / E sous 30 mm : vigilance, valeur NON corrigée', () => {
  const raw = { ...RAW, D_HAUT: 20, E_BAS: 10 };
  const flags = check(raw, CLIENT, 'ras');
  assert.ok(flags.some((f) => f.param === 'D_HAUT' && f.level === 'vigilance'));
  assert.ok(flags.some((f) => f.param === 'E_BAS' && f.level === 'vigilance'));
  assert.equal(get(prepare(raw, CLIENT, {}, {}, 'ras'), 'D_HAUT').computed, 20);
});

test('écart haut / bas au-delà de la tolérance : « à vérifier »', () => {
  const flags = check({ ...RAW, A_BAS: 100 }, CLIENT, 'ras');
  assert.ok(flags.some((f) => f.param === 'A' && f.level === 'a_verifier'));
  assert.ok(!check(RAW, CLIENT, 'ras').some((f) => f.level === 'a_verifier'), '2 mm d’écart : rien');
});

test('cotes manquantes signalées', () => {
  const flags = check({ A_HAUT: 120 }, CLIENT, 'ras');
  for (const k of ['A_BAS', 'B_HAUT', 'PL_HAUT']) assert.ok(flags.some((f) => f.param === k && f.level === 'manquant'), k);
});

test('DECAISSE négatif accepté ; autre cote négative à vérifier', () => {
  assert.ok(!check(RAW, CLIENT, 'ras').some((f) => f.param === 'DECAISSE'));
  assert.ok(check({ ...RAW, PL_LARG: -900 }, CLIENT, 'ras').some((f) => f.param === 'PL_LARG'));
});

test('Profirst : ordre exact, REF puis ETAGE, seules les valeurs VALIDÉES', () => {
  const validated: Values = { A_HAUT: 145, A_BAS: 143, G: 200, F: 2300, DECAISSE: -2.5 };
  const sheet = profirstSheet('ASC1', 'RDC', prepare(RAW, CLIENT, {}, validated, 'saillie'));
  assert.deepEqual(sheet.header, [...PROFIRST_ORDER]);
  assert.equal(sheet.header[0], 'REF');
  assert.equal(sheet.header[1], 'ETAGE');
  assert.equal(sheet.row[0], 'ASC1');
  assert.equal(sheet.row[1], 'RDC');
  assert.equal(sheet.row[sheet.header.indexOf('A_HAUT')], '145');
  assert.equal(sheet.row[sheet.header.indexOf('DECAISSE')], '-2,5', 'décimale à la virgule, signe conservé');
  assert.equal(sheet.row[sheet.header.indexOf('B_HAUT')], '', 'non validée : vide, jamais la valeur brute en silence');
  assert.ok(sheet.missing.includes('B_HAUT'));
});

test('Profirst CSV : point-virgule, 32 colonnes', () => {
  const csv = toCsv(profirstSheet('ASC1', 'N-6', prepare(RAW, CLIENT, {}, { A_HAUT: 145 }, 'saillie')));
  const [h, r] = csv.trim().split('\n');
  assert.equal(h.split(';').length, 32);
  assert.equal(r.split(';').length, 32);
});

import { mergeLatest, nextField, parseSpokenNumber, parseTyped, toCsvMany } from '../src/lib/ebrasementCore.ts';

test('cote suivante proposée : la prochaine non saisie, sans revenir sur les saisies', () => {
  assert.equal(nextField(null, {}), 'A_HAUT');
  assert.equal(nextField('A_HAUT', { A_HAUT: 120 }), 'A_BAS');
  assert.equal(nextField('A_BAS', { A_HAUT: 1, A_BAS: 2, B_HAUT: 3 }), 'B_BAS');
  const all = Object.fromEntries(['A_HAUT', 'A_BAS', 'B_HAUT', 'B_BAS', 'D_HAUT', 'D_BAS', 'E_HAUT', 'E_BAS', 'PL_HAUT', 'PL_LARG', 'DECAISSE'].map((k) => [k, 1]));
  assert.equal(nextField('DECAISSE', all), null);
});

test('versions : la plus récente gagne par cote, les autres cotes restent', () => {
  const m = mergeLatest([
    { category: 'brut', version: 2, vals: { A_BAS: 119 } },
    { category: 'brut', version: 1, vals: { A_HAUT: 120, A_BAS: 118 }, position: 'saillie' },
    { category: 'valide', version: 1, vals: { A_HAUT: 145 } },
  ]);
  assert.deepEqual(m.brut, { A_HAUT: 120, A_BAS: 119 });
  assert.equal(m.position, 'saillie', 'une version sans position ne l’efface pas');
  assert.deepEqual(m.valide, { A_HAUT: 145 });
});

test('dictée : un nombre en chiffres seulement, sinon rien (jamais deviné)', () => {
  assert.equal(parseSpokenNumber('120'), 120);
  assert.equal(parseSpokenNumber('120 mm'), 120);
  assert.equal(parseSpokenNumber('moins 3'), -3);
  assert.equal(parseSpokenNumber('2,5'), 2.5);
  assert.equal(parseSpokenNumber('1 200'), 1200);
  assert.equal(parseSpokenNumber('cent vingt'), null);
  assert.equal(parseSpokenNumber('120 ou 125'), null);
  assert.equal(parseSpokenNumber(''), null);
});

test('saisie : décimale à la virgule et négatif acceptés, texte refusé', () => {
  assert.equal(parseTyped('12,5'), 12.5);
  assert.equal(parseTyped('-3'), -3);
  assert.equal(parseTyped('12a'), null);
  assert.equal(parseTyped(''), null);
  assert.equal(parseTyped(','), null);
});

test('CSV de plusieurs accès : un en-tête, une ligne par accès', () => {
  const p = prepare({}, {}, {}, { A_HAUT: 145 }, 'saillie');
  const csv = toCsvMany([profirstSheet('ASC1', 'RDC', p), profirstSheet('ASC1', 'R+1', p)]);
  const lines = csv.trim().split('\n');
  assert.equal(lines.length, 3);
  assert.ok(lines[1].startsWith('ASC1;RDC;145'));
  assert.ok(lines[2].startsWith('ASC1;R+1;145'));
});

import { conflicts, doorState } from '../src/lib/ebrasementCore.ts';

test('conflit : deux personnes, deux valeurs différentes → signalé, rien écrasé', () => {
  const c = conflicts([
    { category: 'brut', version: 1, vals: { A_HAUT: 120, A_BAS: 118 }, author: 'karim' },
    { category: 'brut', version: 2, vals: { A_HAUT: 124 }, author: 'lucas' },
  ]);
  assert.equal(c.length, 1);
  assert.equal(c[0].param, 'A_HAUT');
  assert.deepEqual(c[0].values.map((v) => v.value), [120, 124]);
});

test('pas de conflit : même personne qui se corrige, ou deux personnes d’accord', () => {
  assert.equal(conflicts([
    { category: 'brut', version: 1, vals: { A_HAUT: 120 }, author: 'karim' },
    { category: 'brut', version: 2, vals: { A_HAUT: 121 }, author: 'karim' },
  ]).length, 0);
  assert.equal(conflicts([
    { category: 'brut', version: 1, vals: { A_HAUT: 120 }, author: 'karim' },
    { category: 'brut', version: 2, vals: { A_HAUT: 120 }, author: 'lucas' },
  ]).length, 0);
});

test('état des portes : validé > relevé > sur le téléphone > à relever', () => {
  assert.equal(doorState([], false), 'a_relever');
  assert.equal(doorState([], true), 'sur_telephone');
  assert.equal(doorState(['brut'], true), 'releve');
  assert.equal(doorState(['brut', 'valide'], false), 'valide');
});

import { rowsToSend } from '../src/lib/ebrasementCore.ts';

test('tableau : seules les cases saisies et changées partent, ligne par ligne', () => {
  const r = rowsToSend(
    { p1: { A_HAUT: 120 } },
    { p1: { A_HAUT: '120', A_BAS: '118' }, p2: { B_HAUT: '95,5', B_BAS: '' }, p3: { A_HAUT: '' } },
  );
  assert.deepEqual(r, [
    { access: 'p1', vals: { A_BAS: 118 }, invalid: [] },
    { access: 'p2', vals: { B_HAUT: 95.5 }, invalid: [] },
  ]);
});

test('tableau : une case illisible est signalée, jamais envoyée', () => {
  const r = rowsToSend({}, { p1: { A_HAUT: '12a', A_BAS: '-3' } });
  assert.deepEqual(r, [{ access: 'p1', vals: { A_BAS: -3 }, invalid: ['A_HAUT'] }]);
});
