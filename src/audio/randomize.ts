import spec from '../../spec/step-sequencer.spec.json';
import {STEPS, TRACK_IDS, parseDrumPattern, type BassStep, type DrumPattern} from './patterns';

// Genre-aware randomisation (spec: genres.randomize). Anchors stay; the rest varies.
const pick = <T,>(list: T[]) => list[Math.floor(Math.random() * list.length)];
const chance = (p: number) => Math.random() < p;
const clamp = (v: number, lo: number, hi: number) => Math.min(hi, Math.max(lo, v));

type DrumRule = {lock: number[]; add: [number, number][]; vel: number[]};
type BassRule = {play: number[]; notes: number[]; accent: number; glide: number; root: boolean};

// --- Genre variations -------------------------------------------------------
// Each genre has its spec rules ("classic") plus extra feels. RANDOM picks one at
// random (never the same one twice in a row) and applies the usual chance jitter.
type Tracks = Record<(typeof TRACK_IDS)[number], DrumRule>;
const EVEN = [0, 2, 4, 6, 8, 10, 12, 14];
const ODD = [1, 3, 5, 7, 9, 11, 13, 15];
const ALL = [...EVEN, ...ODD];
const BEATS = [0, 4, 8, 12];
const OFF = [2, 6, 10, 14];
type Adds = [number[], number][];
const R = (lock: number[], add: Adds = [], vel: number[] = [3, 4]): DrumRule => ({
  lock, add: add.flatMap(([steps, p]) => steps.map(s => [s, p] as [number, number])), vel
});
const T = (kick: DrumRule, snare: DrumRule, openHat: DrumRule, closedHat: DrumRule): Tracks => ({kick, snare, openHat, closedHat});

const VARIANTS: Record<string, Tracks[]> = {
  house: [
    // Disco: busy 16th hats, open hat on every off-beat
    T(R(BEATS), R([4, 12]), R([], [[OFF, 0.9]], [3]), R([], [[ODD, 0.85], [EVEN, 0.3]], [1, 2])),
    // Deep: sparse and soft
    T(R(BEATS, [], [3]), R([12], [[[4], 0.5]], [2, 3]), R([], [[[6, 14], 0.5]], [1, 2]), R([], [[OFF, 0.6]], [1, 2])),
    // Chicago: ghost snares around the backbeat
    T(R(BEATS), R([4, 12], [[[7, 15], 0.35]], [1, 2, 3]), R([], [[OFF, 0.6]], [2, 3]), R([], [[ODD, 0.7]], [1, 2]))
  ],
  techno: [
    // Minimal: few hits, off-beat open hat
    T(R(BEATS, [], [4]), R([], [[[12], 0.5]], [2]), R([], [[OFF, 0.5]], [1, 2]), R([], [[OFF, 0.5], [ODD, 0.2]], [1, 2])),
    // Hard: extra kick before the beat, loud claps
    T(R(BEATS, [[[3, 7, 11, 15], 0.6]], [3, 4]), R([], [[[4, 12], 0.9]], [3, 4]), R([], [[OFF, 0.5]], [2, 3]), R([], [[ALL, 0.5]], [2, 3])),
    // Broken: syncopated kick
    T(R([0], [[[3, 6, 10, 13], 0.7]], [3, 4]), R([], [[[4, 12], 0.6], [[7, 15], 0.2]], [2, 3]), R([], [[[2, 10, 14], 0.5]], [2, 3]), R([], [[EVEN, 0.7]], [1, 2, 3]))
  ],
  dnb: [
    // Two-step: kick on 1 and the "and" of 3
    T(R([0], [[[10], 1]]), R([4, 12]), R([], [[[14], 0.3]], [2, 3]), R([], [[EVEN, 0.9]], [2, 3])),
    // Amen-style: chopped snares
    T(R([0], [[[2], 0.8], [[10], 0.9], [[11], 0.5]]), R([4, 12], [[[7, 9, 14], 0.55]], [1, 2, 3]), R([], [[[14], 0.2]], [2]), R([], [[EVEN, 0.9]], [2, 3])),
    // Roller: steady 16th hats
    T(R([0], [[[10], 0.9], [[7], 0.3]]), R([4, 12]), R([], [[[6], 0.2]], [2]), R([], [[ALL, 0.85]], [1, 2])),
    // Liquid: soft ghost snares
    T(R([0], [[[10], 0.7], [[3], 0.3]]), R([4, 12], [[[7, 15], 0.4]], [1, 2, 3]), R([], [[[2, 10], 0.3]], [1, 2]), R([], [[EVEN, 0.7]], [1, 2]))
  ],
  acid: [
    // Off-beat open hats
    T(R(BEATS, [], [4]), R([], [[[4, 12], 0.6]], [2, 3]), R([], [[OFF, 0.95]], [3]), R([], [[ODD, 0.3]], [1, 2])),
    // Pumping: extra kick pickups
    T(R(BEATS, [[[14], 0.6], [[6], 0.3]], [3, 4]), R([], [[[4, 12], 0.9]], [3, 4]), R([], [[[2, 10], 0.6]], [2, 3]), R([], [[ODD, 0.6]], [1, 2]))
  ],
  electro: [
    // Planet-Rock style: syncopated kick, claps on 2 and 4
    T(R([0], [[[3, 6, 10, 11], 0.7]], [3, 4]), R([4, 12]), R([], [[[14], 0.5]], [2, 3]), R([], [[ODD, 0.8]], [1, 2])),
    // Miami bass: heavy kick, steady hats
    T(R([0], [[[2, 3, 7, 10], 0.6]], [4]), R([4, 12]), R([], [[[15], 0.4]], [2]), R([], [[OFF, 0.8]], [1, 2])),
    // Stripped
    T(R([0], [[[10], 0.7]], [3, 4]), R([12], [[[4], 0.5]], [3, 4]), R([], [[[14], 0.3]], [2]), R([], [[EVEN, 0.6]], [1, 2]))
  ],
  breakbeat: [
    // Funky-drummer style
    T(R([0], [[[10, 11], 0.8], [[2], 0.3]]), R([4, 12], [[[7, 9, 15], 0.4]], [1, 2, 3]), R([], [[[14], 0.5]], [2]), R([], [[EVEN, 0.9]], [2, 3])),
    // Big beat: heavy kick and snare
    T(R([0, 8], [[[2, 10], 0.6]], [4]), R([4, 12], [], [4]), R([], [[[6, 14], 0.7]], [2, 3]), R([], [[ALL, 0.5]], [1, 2])),
    // Jungle: chopped snares
    T(R([0], [[[2, 10], 0.8]]), R([4, 12], [[[7, 9, 13, 14], 0.6]], [1, 2, 3]), R([], [[[6], 0.2]], [2]), R([], [[EVEN, 0.7]], [2, 3]))
  ],
  trap: [
    // Hat rolls
    T(R([0], [[[7, 10], 0.6]]), R([8], [], [4]), R([], [[[15], 0.3]], [2]), R([], [[[0, 2, 4, 6, 8, 10], 0.85], [[12, 13, 14, 15], 0.95]], [1, 2, 3])),
    // Drill: sliding kicks
    T(R([0], [[[3, 6, 10, 13], 0.7]]), R([8], [[[15], 0.3]], [4]), R([], [[[7], 0.25]], [2]), R([], [[EVEN, 0.8], [[11, 13, 15], 0.5]], [1, 2, 3]))
  ],
  garage: [
    // Speed garage: kick on every beat plus a skip
    T(R(BEATS, [[[10, 14], 0.5]]), R([4, 12], [], [3, 4]), R([], [[[6, 14], 0.6]], [2]), R([], [[EVEN, 0.9]], [2, 3])),
    // Skippy: extra shuffled snare
    T(R([0], [[[10, 11], 0.8], [[6], 0.3]]), R([4, 12], [[[7, 9, 15], 0.45]], [1, 2]), R([], [[[14], 0.6]], [2]), R([], [[EVEN, 0.85], [ODD, 0.3]], [2, 3]))
  ]
};

const lastVariant: Record<string, number> = {};

export function randomDrumPattern(genreId: string): DrumPattern | null {
  const genres = (spec.genres.drums as any[]).filter(g => g.randomRules);
  // Free play / None: roll a random genre first.
  const genre = genres.find(g => g.id === genreId) ?? pick(genres);
  const options: Tracks[] = [genre.randomRules as Tracks, ...(VARIANTS[genre.id] ?? [])];
  let idx = Math.floor(Math.random() * options.length);
  if (options.length > 1 && idx === lastVariant[genre.id]) idx = (idx + 1) % options.length;
  lastVariant[genre.id] = idx;
  const rules = options[idx];
  const starter = parseDrumPattern(genre.pattern);
  const out = {} as DrumPattern;
  TRACK_IDS.forEach(track => {
    const rule = rules[track];
    const row = new Array(STEPS).fill(0);
    rule.add.forEach(([step, p]) => {
      if (chance(p)) row[step] = pick(rule.vel);
    });
    rule.lock.forEach(step => {
      const base = starter[track][step] || pick(rule.vel);
      row[step] = chance(0.25) ? clamp(base + pick([-1, 1]), 1, 4) : base;
    });
    out[track] = row;
  });
  return out;
}

export function randomBassPattern(genreId: string): BassStep[] | null {
  const rules = (spec.genres.bass as any[]).find(g => g.id === genreId)?.randomRules as BassRule | null;
  if (!rules) return null;
  const steps: BassStep[] = Array.from({length: STEPS}, (_, i) => {
    const on = chance(rules.play[i]);
    return {on, note: on ? pick(rules.notes) : 0, accent: on && chance(rules.accent), glide: false};
  });
  if (rules.root) steps[0] = {on: true, note: 0, accent: chance(0.5), glide: false};
  if (!steps.some(x => x.on)) steps[2] = {on: true, note: 0, accent: false, glide: false};
  steps.forEach((x, i) => {
    const prev = steps[(i + STEPS - 1) % STEPS];
    x.glide = x.on && prev.on && chance(rules.glide);
  });
  return steps;
}
