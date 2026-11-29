/**
 * WESHA SMART WEATHER (§133, V1) — logique testable, sans réseau.
 *
 * Règles :
 * - on n'invente aucune donnée : sans réponse de la source, rien n'est affiché ;
 * - la source, l'heure de mise à jour et l'incertitude sont toujours affichées ;
 * - niveaux internes WESHA : « info » (bleu) et « vigilance » (jaune) seulement.
 *   Le rouge (danger / blocage) n'est JAMAIS calculé : il résulte d'une décision
 *   humaine (interruption pour intempéries) ou d'une vigilance officielle ;
 * - les repères ci-dessous sont des seuils météo GÉNÉRAUX, signalés comme tels :
 *   ils ne remplacent ni les limites des équipements (grue, nacelle, échafaudage),
 *   ni les consignes du chantier, ni la vigilance officielle (Météo-France).
 */

export interface HourlyForecast {
  time: string[];
  temperature_2m: (number | null)[];
  apparent_temperature: (number | null)[];
  precipitation: (number | null)[];
  snowfall: (number | null)[];
  wind_speed_10m: (number | null)[];
  wind_gusts_10m: (number | null)[];
  weather_code: (number | null)[];
}
export interface ForecastPayload { hourly: HourlyForecast; timezone?: string }

export type Phenomenon = 'orage' | 'grele' | 'neige' | 'gel' | 'verglas_possible' | 'fortes_pluies' | 'rafales' | 'forte_chaleur' | 'grand_froid' | 'brouillard';
export const PHENOMENON_LABEL: Record<Phenomenon, string> = {
  orage: 'Orage', grele: 'Grêle', neige: 'Neige', gel: 'Gel', verglas_possible: 'Verglas possible',
  fortes_pluies: 'Fortes pluies', rafales: 'Rafales fortes', forte_chaleur: 'Forte chaleur', grand_froid: 'Grand froid', brouillard: 'Brouillard',
};

/** Repères généraux (indicatifs, affichés comme tels à l'écran). */
export const GENERAL_THRESHOLDS = {
  gustKmh: 60,          // rafales
  rainMmPerHour: 8,     // pluie forte sur une heure
  hotApparentC: 33,     // chaleur ressentie
  coldApparentC: -5,    // froid ressenti
};

export interface DaySummary {
  date: string;                 // AAAA-MM-JJ (heure locale du chantier)
  tMin: number | null; tMax: number | null;
  feltMin: number | null; feltMax: number | null;
  rainMm: number; snowCm: number;
  gustMax: number | null; windMax: number | null;
  phenomena: Phenomenon[];
  level: 'info' | 'vigilance';
  workHours: string;            // plage étudiée
}

const WORK_START = 6, WORK_END = 20; // journée de chantier étudiée

function maxOf(a: (number | null)[]): number | null { const v = a.filter((x): x is number => x != null); return v.length ? Math.max(...v) : null; }
function minOf(a: (number | null)[]): number | null { const v = a.filter((x): x is number => x != null); return v.length ? Math.min(...v) : null; }
function sumOf(a: (number | null)[]): number { return Math.round(a.reduce<number>((s, x) => s + (x ?? 0), 0) * 10) / 10; }

/** Résumé jour par jour, sur les heures de chantier (6 h – 20 h). */
export function summarize(p: ForecastPayload): DaySummary[] {
  const h = p.hourly;
  if (!h || !Array.isArray(h.time) || h.time.length === 0) return [];
  const byDay = new Map<string, number[]>();
  h.time.forEach((t, i) => {
    const hour = Number(t.slice(11, 13));
    if (hour < WORK_START || hour > WORK_END) return;
    const d = t.slice(0, 10);
    (byDay.get(d) ?? byDay.set(d, []).get(d)!).push(i);
  });
  const out: DaySummary[] = [];
  for (const [date, idx] of byDay) {
    const pick = <T,>(arr: T[]) => idx.map((i) => arr[i]);
    const codes = pick(h.weather_code);
    const temps = pick(h.temperature_2m);
    const felt = pick(h.apparent_temperature);
    const rain = pick(h.precipitation);
    const snow = pick(h.snowfall);
    const gust = maxOf(pick(h.wind_gusts_10m));
    const ph = new Set<Phenomenon>();
    if (codes.some((c) => c != null && c >= 95)) ph.add('orage');
    if (codes.some((c) => c === 96 || c === 99)) ph.add('grele');
    if (sumOf(snow) > 0 || codes.some((c) => c != null && ((c >= 71 && c <= 77) || c === 85 || c === 86))) ph.add('neige');
    if (codes.some((c) => c === 56 || c === 57 || c === 66 || c === 67)) ph.add('verglas_possible');
    const tMin = minOf(temps);
    if (tMin != null && tMin <= 0) ph.add('gel');
    if (tMin != null && tMin <= 1 && sumOf(rain) > 0) ph.add('verglas_possible');
    if (rain.some((r) => r != null && r >= GENERAL_THRESHOLDS.rainMmPerHour)) ph.add('fortes_pluies');
    if (gust != null && gust >= GENERAL_THRESHOLDS.gustKmh) ph.add('rafales');
    const feltMax = maxOf(felt), feltMin = minOf(felt);
    if (feltMax != null && feltMax >= GENERAL_THRESHOLDS.hotApparentC) ph.add('forte_chaleur');
    if (feltMin != null && feltMin <= GENERAL_THRESHOLDS.coldApparentC) ph.add('grand_froid');
    if (codes.some((c) => c === 45 || c === 48)) ph.add('brouillard');
    out.push({
      date, tMin, tMax: maxOf(temps), feltMin, feltMax, rainMm: sumOf(rain), snowCm: sumOf(snow),
      gustMax: gust, windMax: maxOf(pick(h.wind_speed_10m)), phenomena: [...ph],
      level: ph.size ? 'vigilance' : 'info', workHours: `${WORK_START} h – ${WORK_END} h`,
    });
  }
  return out;
}

/** Incertitude : plus l'échéance est lointaine, moins la prévision est fiable. */
export function uncertaintyLabel(dayIndex: number): string {
  if (dayIndex === 0) return 'Prévision du jour';
  if (dayIndex === 1) return 'Prévision à J+1, assez fiable';
  return `Prévision à J+${dayIndex}, à confirmer`;
}

/** Échéances de surveillance d'une intervention (J-7, J-3, J-1, J). */
export function watchMilestone(interventionDate: string, today: string): 'J-7' | 'J-3' | 'J-1' | 'J' | null {
  const d = Math.round((Date.parse(interventionDate + 'T00:00:00Z') - Date.parse(today + 'T00:00:00Z')) / 86_400_000);
  return d === 7 ? 'J-7' : d === 3 ? 'J-3' : d === 1 ? 'J-1' : d === 0 ? 'J' : null;
}
