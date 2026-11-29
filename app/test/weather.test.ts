// Tests de la logique météo (§133 V1) — node --test
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { summarize, uncertaintyLabel, watchMilestone, type ForecastPayload } from '../src/lib/weatherCore.ts';

/** Fabrique une journée de 24 h avec des valeurs par défaut, modifiables heure par heure. */
function day(date: string, over: Partial<Record<string, (h: number) => number | null>> = {}): ForecastPayload['hourly'] {
  const hours = [...Array(24).keys()];
  const f = (k: string, d: (h: number) => number | null) => hours.map((h) => (over[k] ?? d)(h));
  return {
    time: hours.map((h) => `${date}T${String(h).padStart(2, '0')}:00`),
    temperature_2m: f('t', () => 15), apparent_temperature: f('a', () => 14), precipitation: f('p', () => 0),
    snowfall: f('s', () => 0), wind_speed_10m: f('w', () => 10), wind_gusts_10m: f('g', () => 20), weather_code: f('c', () => 1),
  };
}
const merge = (...ds: ForecastPayload['hourly'][]): ForecastPayload => ({
  hourly: Object.fromEntries(Object.keys(ds[0]).map((k) => [k, ds.flatMap((d) => (d as never as Record<string, unknown[]>)[k])])) as ForecastPayload['hourly'],
});

test('pas de données : rien n’est inventé', () => {
  assert.deepEqual(summarize({ hourly: { time: [], temperature_2m: [], apparent_temperature: [], precipitation: [], snowfall: [], wind_speed_10m: [], wind_gusts_10m: [], weather_code: [] } }), []);
  assert.deepEqual(summarize({} as ForecastPayload), []);
});

test('journée calme : niveau « info », aucun phénomène', () => {
  const [d] = summarize(merge(day('2026-12-01')));
  assert.equal(d.level, 'info');
  assert.deepEqual(d.phenomena, []);
  assert.equal(d.tMax, 15);
});

test('seules les heures de chantier comptent (une rafale à 3 h du matin est ignorée)', () => {
  const [d] = summarize(merge(day('2026-12-01', { g: (h) => (h === 3 ? 90 : 20) })));
  assert.equal(d.gustMax, 20);
  assert.equal(d.level, 'info');
});

test('rafales, orage, grêle, fortes pluies détectés', () => {
  const [d] = summarize(merge(day('2026-12-01', { g: (h) => (h === 14 ? 75 : 20), c: (h) => (h === 16 ? 99 : 1), p: (h) => (h === 16 ? 12 : 0) })));
  for (const p of ['rafales', 'orage', 'grele', 'fortes_pluies']) assert.ok(d.phenomena.includes(p as never), p);
  assert.equal(d.level, 'vigilance');
});

test('gel et verglas possible', () => {
  const [d] = summarize(merge(day('2026-12-01', { t: (h) => (h === 7 ? -2 : 3), p: (h) => (h === 8 ? 0.4 : 0) })));
  assert.ok(d.phenomena.includes('gel'));
  assert.ok(d.phenomena.includes('verglas_possible'));
});

test('forte chaleur et grand froid sur la température ressentie', () => {
  const [hot] = summarize(merge(day('2026-07-01', { a: (h) => (h === 15 ? 35 : 28) })));
  assert.ok(hot.phenomena.includes('forte_chaleur'));
  const [cold] = summarize(merge(day('2026-01-10', { a: (h) => (h === 7 ? -8 : -2), t: () => -1 })));
  assert.ok(cold.phenomena.includes('grand_froid'));
});

test('jamais de rouge calculé automatiquement, même par temps extrême', () => {
  const [d] = summarize(merge(day('2026-12-01', { g: () => 140, c: () => 99, p: () => 40, a: () => -20, t: () => -15 })));
  assert.equal(d.level, 'vigilance');
  assert.notEqual(d.level as string, 'danger');
});

test('valeurs manquantes de la source : ignorées, pas remplacées', () => {
  const [d] = summarize(merge(day('2026-12-01', { g: () => null, t: () => null })));
  assert.equal(d.gustMax, null);
  assert.equal(d.tMin, null);
});

test('plusieurs jours, dans l’ordre', () => {
  const s = summarize(merge(day('2026-12-01'), day('2026-12-02', { g: () => 70 })));
  assert.deepEqual(s.map((x) => x.date), ['2026-12-01', '2026-12-02']);
  assert.equal(s[1].level, 'vigilance');
});

test('incertitude affichée selon l’échéance', () => {
  assert.match(uncertaintyLabel(0), /du jour/);
  assert.match(uncertaintyLabel(3), /à confirmer/);
});

test('échéances de surveillance J-7, J-3, J-1, J', () => {
  assert.equal(watchMilestone('2026-12-08', '2026-12-01'), 'J-7');
  assert.equal(watchMilestone('2026-12-04', '2026-12-01'), 'J-3');
  assert.equal(watchMilestone('2026-12-02', '2026-12-01'), 'J-1');
  assert.equal(watchMilestone('2026-12-01', '2026-12-01'), 'J');
  assert.equal(watchMilestone('2026-12-06', '2026-12-01'), null);
});
