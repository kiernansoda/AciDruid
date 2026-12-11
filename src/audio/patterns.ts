import spec from '../../spec/step-sequencer.spec.json';

export const STEPS = 16;
export type TrackId = 'kick' | 'snare' | 'openHat' | 'closedHat';
export const TRACK_IDS: TrackId[] = ['kick', 'snare', 'openHat', 'closedHat'];
export type DrumPattern = Record<TrackId, number[]>; // velocity 0-4 per step

export type BassStep = {on: boolean; note: number; accent: boolean; glide: boolean};

export type DrumGenre = {id: string; label: string; bpm: number; pattern: Record<TrackId, string>};

export const DRUM_GENRES: DrumGenre[] = (spec.genres.drums as any[]).map(g => ({
  id: g.id,
  label: g.label,
  bpm: g.bpm,
  pattern: g.pattern
}));

export const BASS_GENRES: {id: string; label: string; pattern: string}[] = (
  spec.bass.genres as any[]
).map(g => ({id: g.id, label: g.label, pattern: g.pattern}));

export function parseDrumPattern(strings: Record<TrackId, string>): DrumPattern {
  const out = {} as DrumPattern;
  TRACK_IDS.forEach(t => {
    out[t] = strings[t].split('').map(Number);
  });
  return out;
}

export function emptyBass(): BassStep[] {
  return Array.from({length: STEPS}, () => ({on: false, note: 0, accent: false, glide: false}));
}

// '-' rest, else <semitones above C2>[a = accent][g = glide]
export function parseBassPattern(text: string): BassStep[] {
  const tokens = text.trim().split(/\s+/);
  return Array.from({length: STEPS}, (_, i) => {
    const token = tokens[i] || '-';
    if (token === '-') return {on: false, note: 0, accent: false, glide: false};
    const note = parseInt(token, 10) || 0;
    return {
      on: true,
      note: Math.min(24, Math.max(0, note)),
      accent: token.includes('a'),
      glide: token.includes('g')
    };
  });
}
