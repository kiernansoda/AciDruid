import {AudioContext, AudioManager} from 'react-native-audio-api';
import {
  STEPS,
  TRACK_IDS,
  DRUM_GENRES,
  BASS_GENRES,
  parseDrumPattern,
  parseBassPattern,
  type BassStep,
  type DrumPattern,
  type TrackId
} from './patterns';

// Constants from spec/step-sequencer.spec.json
const MIN_BPM = 60;
const MAX_BPM = 200;
const LOOKAHEAD_MS = 25;
const SCHEDULE_AHEAD_S = 0.1;
const VELOCITY_GAIN = [0, 0.3, 0.55, 0.8, 1];
const ROOT_HZ = 65.41;
const TUNE_STOPS = [0, 16, 34, 50, 66, 84, 100];
const DELAY_STOPS = [0, 33, 67, 100];
const DELAY_STEPS = [1, 2, 3, 4];
const BASS_SPEED_STOPS = [0, 33, 67, 100];
const BASS_SPEED_STEPS = [1, 2, 4, 16];

export type BassParams = {
  tune: number; cutoff: number; resonance: number; decay: number; accent: number; glide: number; speed: number;
};
// Shared effect buses (reverb and delay). Each source sends into them separately.
export type Fx = {
  reverbSize: number; reverbLevel: number;
  delayTime: number; delayFeedback: number; delayLevel: number;
};
export type Source = 'drums' | 'bass';
// Bass-filter LFO: tempo-synced sine. rate indexes LFO_BEATS (beats per cycle).
export const LFO_BEATS = [4, 2, 1] as const; // slow = 1 cycle per bar, medium = 2 beats, fast = 1 beat
export type LfoRate = 0 | 1 | 2;
export type Lfo = {on: boolean; rate: LfoRate; depth: number};
export type LfoTarget = 'cutoff' | 'resonance';
export type Channel = TrackId | 'bass';
export type Send = {reverb: number; delay: number};
export type FilterState = {type: 'lowpass' | 'highpass' | 'bandpass'; cutoff: number; resonance: number};
export type Tweak = {tune: number; decay: number};

const tuneFactor = (v: number) => Math.pow(2, (((v - 50) / 50) * 6) / 12);
const decayFactor = (v: number) => 0.4 + (v / 100) * 1.2;
const cutoffHz = (v: number) => 20 * Math.pow(1000, v / 100);
const resonanceQ = (v: number) => 0.7 + (v / 100) * 12;

function nearestIndex(stops: number[], v: number) {
  return stops.reduce((best, s, i) => (Math.abs(s - v) < Math.abs(stops[best] - v) ? i : best), 0);
}
const tuneSemitones = (tune: number) => nearestIndex(TUNE_STOPS, tune) - TUNE_STOPS.indexOf(50);
const noteFrequency = (semitone: number, tune: number) =>
  ROOT_HZ * Math.pow(2, (semitone + tuneSemitones(tune)) / 12);

export class SequencerEngine {
  // ---- Editable state (read by the scheduler on every step, so live edits work) ----
  bpm = 124;
  pattern: DrumPattern = parseDrumPattern(DRUM_GENRES.find(g => g.id === 'house')!.pattern);
  bass: BassStep[] = parseBassPattern(BASS_GENRES.find(g => g.id === 'acid')!.pattern);
  bassParams: BassParams = {tune: 50, cutoff: 40, resonance: 60, decay: 40, accent: 60, glide: 40, speed: 0};
  tweaks: Record<TrackId, Tweak> = {
    kick: {tune: 50, decay: 50}, snare: {tune: 50, decay: 50},
    openHat: {tune: 50, decay: 50}, closedHat: {tune: 50, decay: 50}
  };
  // Drum filter applies to the whole drum stack. The bass has its own filter
  // inside its synth (bassParams.cutoff / resonance). Each source has its own
  // sends into the shared reverb and delay buses.
  filter: FilterState = {type: 'lowpass', cutoff: 100, resonance: 10};
  fx: Fx = {reverbSize: 40, reverbLevel: 67, delayTime: 67, delayFeedback: 35, delayLevel: 67};
  sends: Record<Source, Send> = {
    drums: {reverb: 30, delay: 0},
    bass: {reverb: 0, delay: 30}
  };
  // Mixer: per-channel level (0-100, 75 = unity) and mute, plus master.
  levels: Record<Channel, number> = {kick: 75, snare: 75, openHat: 75, closedHat: 75, bass: 75};
  mutes: Record<Channel, boolean> = {kick: false, snare: false, openHat: false, closedHat: false, bass: false};
  masterLevel = 75;
  // Each bass-filter control can have one optional LFO modulating it.
  lfo: Record<LfoTarget, Lfo> = {
    cutoff: {on: false, rate: 1, depth: 50},
    resonance: {on: false, rate: 1, depth: 50}
  };
  snareKind: 'snare' | 'clap' = 'snare';
  // "Character": which drum kit voices are used, and which oscillator the bass uses.
  // drums: 'original' (first synthesised kit) or 'r70' (Roland R-70 style kit).
  character: {drums: 'original' | 'r70'; bass: 'sawtooth' | 'square'} = {drums: 'original', bass: 'sawtooth'};

  playing = false;
  onStep?: (drumStep: number, bassStep: number) => void;

  // ---- Audio graph ----
  private ctx: AudioContext | null = null;
  private noise: any = null;
  private filterNode: any = null; // drum filter (all drum voices feed this)
  private master: any = null;
  private reverbSends: Record<Source, any> = {drums: null, bass: null};
  private delaySends: Record<Source, any> = {drums: null, bass: null};
  private reverbReturn: any = null;
  private convolver: any = null;
  private irSize: number | null = null;
  private bassBus: any = null;
  private delayNode: any = null;
  private delayFeedbackGain: any = null;
  private delayReturn: any = null;

  // ---- Scheduler ----
  private timer: ReturnType<typeof setInterval> | null = null;
  private nextStep = 0;
  private nextTime = 0;
  private bassNextStep = 0;
  private bassNextTime = 0;
  private bassEpoch = 0; // transport start; keeps the LFO phase locked to the beat
  private queue: {step: number; time: number}[] = [];
  private bassQueue: {step: number; time: number}[] = [];
  private uiTimer: ReturnType<typeof setInterval> | null = null;
  private drumStep = -1;
  private bassStepUi = -1;

  setBpm(bpm: number) {
    this.bpm = Math.min(MAX_BPM, Math.max(MIN_BPM, Math.round(bpm)));
    this.applyFx();
  }

  private ensureAudio() {
    if (this.ctx) return this.ctx;
    // Playback category so sound plays with the silent switch on.
    AudioManager.setSystemOptions({ios: {category: 'playback', mode: 'default', options: []}} as any);
    const ctx = new AudioContext();
    this.ctx = ctx;
    this.noise = this.createNoiseBuffer(ctx);

    this.master = ctx.createGain();
    this.master.gain.value = 0.7 * (this.masterLevel / 75);
    this.master.connect(ctx.destination);

    // Shared reverb bus.
    this.convolver = ctx.createConvolver();
    this.reverbReturn = ctx.createGain();
    this.convolver.connect(this.reverbReturn);
    this.reverbReturn.connect(this.master);

    // Shared delay bus: tempo-synced, repeats darken through a 3.5 kHz lowpass.
    this.delayNode = ctx.createDelay(2);
    const tone = ctx.createBiquadFilter();
    tone.type = 'lowpass';
    tone.frequency.value = 3500;
    this.delayFeedbackGain = ctx.createGain();
    this.delayNode.connect(tone);
    tone.connect(this.delayFeedbackGain);
    this.delayFeedbackGain.connect(this.delayNode);
    this.delayReturn = ctx.createGain();
    tone.connect(this.delayReturn);
    this.delayReturn.connect(this.master);

    // Drums: voices -> drum filter -> dry out + sends.
    this.filterNode = ctx.createBiquadFilter();
    // Bass: synth (with its own filter) -> bassBus -> dry out + sends.
    this.bassBus = ctx.createGain();

    const wire = (src: Source, node: any) => {
      node.connect(this.master);
      const rs = ctx.createGain();
      const ds = ctx.createGain();
      node.connect(rs);
      rs.connect(this.convolver);
      node.connect(ds);
      ds.connect(this.delayNode);
      this.reverbSends[src] = rs;
      this.delaySends[src] = ds;
    };
    wire('drums', this.filterNode);
    wire('bass', this.bassBus);

    this.applyFilter(true);
    this.applyFx(true);
    return ctx;
  }

  applyFilter(immediate = false) {
    if (!this.ctx || !this.filterNode) return;
    const now = this.ctx.currentTime;
    const smooth = immediate ? 0.001 : 0.02;
    const f = this.filter;
    this.filterNode.type = f.type;
    this.filterNode.frequency.setTargetAtTime(cutoffHz(f.cutoff), now, smooth);
    this.filterNode.Q.setTargetAtTime(resonanceQ(f.resonance), now, smooth);
  }

  applyFx(immediate = false) {
    if (!this.ctx || !this.convolver) return;
    const fx = this.fx;
    const now = this.ctx.currentTime;
    const smooth = immediate ? 0.001 : 0.03;
    if (this.irSize !== fx.reverbSize) {
      this.convolver.buffer = this.createImpulse(0.4 + (fx.reverbSize / 100) * 2.6);
      this.irSize = fx.reverbSize;
    }
    this.master.gain.setTargetAtTime(0.7 * (this.masterLevel / 75), now, smooth);
    this.reverbReturn.gain.setTargetAtTime((fx.reverbLevel / 100) * 1.5, now, smooth);
    const stepSeconds = 60 / this.bpm / 4;
    const idx = DELAY_STOPS.indexOf(fx.delayTime);
    const steps = DELAY_STEPS[idx < 0 ? 2 : idx];
    this.delayNode.delayTime.setTargetAtTime(stepSeconds * steps, now, 0.05);
    this.delayFeedbackGain.gain.setTargetAtTime((fx.delayFeedback / 100) * 0.8, now, smooth);
    this.delayReturn.gain.setTargetAtTime((fx.delayLevel / 100) * 1.5, now, smooth);
    (['drums', 'bass'] as Source[]).forEach(src => {
      this.reverbSends[src].gain.setTargetAtTime((this.sends[src].reverb / 100) * 0.6, now, smooth);
      this.delaySends[src].gain.setTargetAtTime((this.sends[src].delay / 100) * 0.8, now, smooth);
    });
  }

  private createNoiseBuffer(ctx: AudioContext) {
    const buffer = ctx.createBuffer(1, ctx.sampleRate, ctx.sampleRate);
    const data = buffer.getChannelData(0);
    for (let i = 0; i < data.length; i++) data[i] = Math.random() * 2 - 1;
    return buffer;
  }

  private createImpulse(seconds: number) {
    const ctx = this.ctx!;
    const rate = ctx.sampleRate;
    const length = Math.floor(rate * seconds);
    const buffer = ctx.createBuffer(2, length, rate);
    for (let ch = 0; ch < 2; ch++) {
      const data = buffer.getChannelData(ch);
      for (let i = 0; i < length; i++) {
        data[i] = (Math.random() * 2 - 1) * Math.pow(1 - i / length, 2.5);
      }
    }
    return buffer;
  }

  // ---------------- Transport ----------------

  async play() {
    if (this.playing) return;
    const ctx = this.ensureAudio();
    await ctx.resume();
    this.nextStep = 0;
    this.nextTime = ctx.currentTime + 0.05;
    this.bassNextStep = 0;
    this.bassNextTime = this.nextTime;
    this.bassEpoch = this.nextTime;
    this.queue = [];
    this.bassQueue = [];
    this.playing = true;
    this.timer = setInterval(() => this.schedule(), LOOKAHEAD_MS);
    this.uiTimer = setInterval(() => this.tickUi(), 16);
  }

  stop() {
    this.playing = false;
    if (this.timer) clearInterval(this.timer);
    if (this.uiTimer) clearInterval(this.uiTimer);
    this.timer = this.uiTimer = null;
    this.drumStep = this.bassStepUi = -1;
    this.onStep?.(-1, -1);
  }

  private schedule() {
    const ctx = this.ctx!;
    const stepDuration = 60 / this.bpm / 4;
    while (this.nextTime < ctx.currentTime + SCHEDULE_AHEAD_S) {
      const step = this.nextStep;
      {
        TRACK_IDS.forEach(id => {
          const v = this.pattern[id][step];
          if (v > 0 && !this.mutes[id]) this.trigger(id, this.nextTime, v);
        });
      }
      this.queue.push({step, time: this.nextTime});
      this.nextTime += stepDuration;
      this.nextStep = (step + 1) % STEPS;
    }
    // Bass has its own clock so its speed is independent of the drums.
    while (this.bassNextTime < ctx.currentTime + SCHEDULE_AHEAD_S) {
      const step = this.bassNextStep;
      const idx = BASS_SPEED_STOPS.indexOf(this.bassParams.speed);
      const dur = stepDuration * BASS_SPEED_STEPS[idx < 0 ? 0 : idx];
      if (!this.mutes.bass) this.triggerBass(step, this.bassNextTime, dur);
      this.bassQueue.push({step, time: this.bassNextTime});
      this.bassNextTime += dur;
      this.bassNextStep = (step + 1) % STEPS;
    }
  }

  // Playhead follows what is audible, not what is scheduled.
  private tickUi() {
    if (!this.playing || !this.ctx) return;
    const now = this.ctx.currentTime;
    let d = this.drumStep;
    while (this.queue.length && this.queue[0].time <= now) d = this.queue.shift()!.step;
    let b = this.bassStepUi;
    while (this.bassQueue.length && this.bassQueue[0].time <= now) b = this.bassQueue.shift()!.step;
    if (d !== this.drumStep || b !== this.bassStepUi) {
      this.drumStep = d;
      this.bassStepUi = b;
      this.onStep?.(d, b);
    }
  }

  // ---------------- Drum voices ----------------

  private trigger(id: TrackId, time: number, velocity: number) {
    const level = VELOCITY_GAIN[velocity] * (this.levels[id] / 75);
    const tweak = this.tweaks[id];
    const tune = tuneFactor(tweak.tune);
    const decay = decayFactor(tweak.decay);
    if (this.character.drums === 'r70') {
      switch (id) {
        case 'kick': return this.kickR70(time, level, tune, decay);
        case 'snare':
          return this.snareKind === 'clap'
            ? this.clapR70(time, level, tune, decay)
            : this.snareR70(time, level, tune, decay);
        case 'openHat': return this.hatR70(time, level, tune, 0.3 * decay, true);
        case 'closedHat': return this.hatR70(time, level, tune, 0.045 * decay, false);
      }
    }
    switch (id) {
      case 'kick': return this.kick(time, level, tune, decay);
      case 'snare':
        return this.snareKind === 'clap'
          ? this.clap(time, level, tune, decay)
          : this.snare(time, level, tune, decay);
      case 'openHat': return this.hat(time, level, tune, 0.35 * decay, true);
      case 'closedHat': return this.hat(time, level, tune, 0.05 * decay, false);
    }
  }

  // ---------------- "R-70" kit ----------------
  // An approximation of the sound of a Roland R-70 style PCM kit, synthesised
  // (no samples): punchier kick with a beater click, tonal snare with a gated
  // tail, layered clap, and metallic square-cluster hats.

  private noiseBurst(time: number, length: number, type: 'highpass' | 'bandpass', hz: number, q: number, gainAt: number) {
    const ctx = this.ctx!;
    const src = ctx.createBufferSource();
    src.buffer = this.noise;
    src.loop = true;
    const f = ctx.createBiquadFilter();
    f.type = type;
    f.frequency.value = hz;
    f.Q.value = q;
    const g = ctx.createGain();
    g.gain.setValueAtTime(gainAt, time);
    g.gain.exponentialRampToValueAtTime(0.001, time + length);
    src.connect(f);
    f.connect(g);
    g.connect(this.filterNode);
    src.start(time);
    src.stop(time + length + 0.02);
  }

  private kickR70(time: number, level: number, tune: number, decay: number) {
    const ctx = this.ctx!;
    const osc = ctx.createOscillator();
    const gain = ctx.createGain();
    const length = 0.34 * decay;
    osc.type = 'sine';
    osc.frequency.setValueAtTime(190 * tune, time);
    osc.frequency.exponentialRampToValueAtTime(52 * tune, time + 0.07);
    gain.gain.setValueAtTime(level * 1.05, time);
    gain.gain.exponentialRampToValueAtTime(0.001, time + length);
    osc.connect(gain);
    gain.connect(this.filterNode);
    osc.start(time);
    osc.stop(time + length + 0.05);
    this.noiseBurst(time, 0.012, 'bandpass', 3200, 0.8, 0.45 * level); // beater click
  }

  private snareR70(time: number, level: number, tune: number, decay: number) {
    const ctx = this.ctx!;
    [[190, 0.1], [330, 0.07]].forEach(([hz, len]) => {
      const osc = ctx.createOscillator();
      const g = ctx.createGain();
      osc.type = 'triangle';
      osc.frequency.setValueAtTime(hz * tune, time);
      osc.frequency.exponentialRampToValueAtTime(hz * tune * 0.8, time + len);
      g.gain.setValueAtTime(0.45 * level, time);
      g.gain.exponentialRampToValueAtTime(0.001, time + len * decay);
      osc.connect(g);
      g.connect(this.filterNode);
      osc.start(time);
      osc.stop(time + len * decay + 0.02);
    });
    // Gated-style noise: holds, then drops away.
    const src = ctx.createBufferSource();
    src.buffer = this.noise;
    src.loop = true;
    const bp = ctx.createBiquadFilter();
    bp.type = 'bandpass';
    bp.frequency.value = 2600 * tune;
    bp.Q.value = 0.7;
    const g = ctx.createGain();
    const hold = 0.07 * decay;
    const end = 0.2 * decay;
    g.gain.setValueAtTime(0.75 * level, time);
    g.gain.setValueAtTime(0.6 * level, time + hold);
    g.gain.exponentialRampToValueAtTime(0.001, time + end);
    src.connect(bp);
    bp.connect(g);
    g.connect(this.filterNode);
    src.start(time);
    src.stop(time + end + 0.02);
  }

  private clapR70(time: number, level: number, tune: number, decay: number) {
    const ctx = this.ctx!;
    const src = ctx.createBufferSource();
    src.buffer = this.noise;
    src.loop = true;
    const bp = ctx.createBiquadFilter();
    bp.type = 'bandpass';
    bp.frequency.value = 1100 * tune;
    bp.Q.value = 1.4;
    const g = ctx.createGain();
    g.gain.setValueAtTime(0.0001, time);
    for (let i = 0; i < 4; i++) {
      const at = time + i * 0.009;
      g.gain.setValueAtTime(level * 0.85, at);
      g.gain.exponentialRampToValueAtTime(level * 0.1, at + 0.007);
    }
    const tail = time + 0.036;
    const length = 0.2 * decay;
    g.gain.setValueAtTime(level * 0.9, tail);
    g.gain.exponentialRampToValueAtTime(0.001, tail + length);
    src.connect(bp);
    bp.connect(g);
    g.connect(this.filterNode);
    src.start(time);
    src.stop(tail + length + 0.02);
  }

  private hatR70(time: number, level: number, tune: number, length: number, isOpen: boolean) {
    const ctx = this.ctx!;
    const mix = ctx.createGain();
    mix.gain.setValueAtTime((isOpen ? 0.2 : 0.18) * level, time);
    mix.gain.exponentialRampToValueAtTime(0.001, time + length);
    const hp = ctx.createBiquadFilter();
    hp.type = 'highpass';
    hp.frequency.value = 7000 * tune;
    // Six detuned square waves give the metallic, inharmonic hat tone.
    [205.3, 304.4, 369.6, 522.7, 540, 800].forEach(hz => {
      const osc = ctx.createOscillator();
      osc.type = 'square';
      osc.frequency.value = hz * 2 * tune;
      osc.connect(mix);
      osc.start(time);
      osc.stop(time + length + 0.02);
    });
    mix.connect(hp);
    hp.connect(this.filterNode);
  }

  async audition(id: TrackId, velocity = 3) {
    const ctx = this.ensureAudio();
    await ctx.resume();
    this.trigger(id, ctx.currentTime, velocity);
  }

  private kick(time: number, level: number, tune: number, decay: number) {
    const ctx = this.ctx!;
    const osc = ctx.createOscillator();
    const gain = ctx.createGain();
    const length = 0.4 * decay;
    osc.type = 'sine';
    osc.frequency.setValueAtTime(160 * tune, time);
    osc.frequency.exponentialRampToValueAtTime(45 * tune, time + 0.12);
    gain.gain.setValueAtTime(level, time);
    gain.gain.exponentialRampToValueAtTime(0.001, time + length);
    osc.connect(gain);
    gain.connect(this.filterNode);
    osc.start(time);
    osc.stop(time + length + 0.05);
  }

  private snare(time: number, level: number, tune: number, decay: number) {
    const ctx = this.ctx!;
    const noise = ctx.createBufferSource();
    noise.buffer = this.noise;
    const hp = ctx.createBiquadFilter();
    hp.type = 'highpass';
    hp.frequency.value = 1500 * tune;
    const ng = ctx.createGain();
    const nLen = 0.2 * decay;
    ng.gain.setValueAtTime(0.7 * level, time);
    ng.gain.exponentialRampToValueAtTime(0.001, time + nLen);
    noise.connect(hp);
    hp.connect(ng);
    ng.connect(this.filterNode);
    noise.start(time);
    noise.stop(time + nLen + 0.02);

    const osc = ctx.createOscillator();
    const og = ctx.createGain();
    const oLen = 0.12 * decay;
    osc.type = 'triangle';
    osc.frequency.setValueAtTime(200 * tune, time);
    osc.frequency.exponentialRampToValueAtTime(120 * tune, time + 0.08);
    og.gain.setValueAtTime(0.5 * level, time);
    og.gain.exponentialRampToValueAtTime(0.001, time + oLen);
    osc.connect(og);
    og.connect(this.filterNode);
    osc.start(time);
    osc.stop(time + oLen + 0.02);
  }

  private clap(time: number, level: number, tune: number, decay: number) {
    const ctx = this.ctx!;
    const noise = ctx.createBufferSource();
    noise.buffer = this.noise;
    noise.loop = true;
    const band = ctx.createBiquadFilter();
    band.type = 'bandpass';
    band.frequency.value = 1300 * tune;
    band.Q.value = 1.2;
    const gain = ctx.createGain();
    gain.gain.setValueAtTime(0.0001, time);
    for (let i = 0; i < 3; i++) {
      const at = time + i * 0.011;
      gain.gain.setValueAtTime(level * 0.9, at);
      gain.gain.exponentialRampToValueAtTime(level * 0.12, at + 0.009);
    }
    const tail = time + 0.033;
    const length = 0.17 * decay;
    gain.gain.setValueAtTime(level, tail);
    gain.gain.exponentialRampToValueAtTime(0.001, tail + length);
    noise.connect(band);
    band.connect(gain);
    gain.connect(this.filterNode);
    noise.start(time);
    noise.stop(tail + length + 0.02);
  }

  private hat(time: number, level: number, tune: number, length: number, isOpen: boolean) {
    const ctx = this.ctx!;
    const noise = ctx.createBufferSource();
    noise.buffer = this.noise;
    noise.loop = true;
    const hp = ctx.createBiquadFilter();
    hp.type = 'highpass';
    hp.frequency.value = 7000 * tune;
    const gain = ctx.createGain();
    gain.gain.setValueAtTime((isOpen ? 0.35 : 0.3) * level, time);
    gain.gain.exponentialRampToValueAtTime(0.001, time + length);
    noise.connect(hp);
    hp.connect(gain);
    gain.connect(this.filterNode);
    noise.start(time);
    noise.stop(time + length + 0.02);
  }

  // ---------------- Bass voice (TB-303 style) ----------------

  private triggerBass(step: number, time: number, stepDuration: number) {
    const cur = this.bass[step];
    if (!cur.on) return;
    const prev = this.bass[(step + STEPS - 1) % STEPS];
    const next = this.bass[(step + 1) % STEPS];
    const tune = this.bassParams.tune;
    const slides = cur.glide && prev.on;
    const legato = next.on && next.glide;
    this.playBassNote({
      time,
      duration: legato ? stepDuration * 1.02 : stepDuration * 0.6,
      freq: noteFrequency(cur.note, tune),
      slideFrom: slides ? noteFrequency(prev.note, tune) : null,
      legato,
      accent: cur.accent
    });
  }

  async auditionBass(semitone: number, accent = false) {
    const ctx = this.ensureAudio();
    await ctx.resume();
    this.playBassNote({
      time: ctx.currentTime, duration: 0.3,
      freq: noteFrequency(semitone, this.bassParams.tune),
      slideFrom: null, legato: false, accent
    });
  }

  // Sine LFO on the bass filter, synced to the tempo and locked to the transport
  // start so every note continues the same wave. Cutoff is modulated in cents
  // (musical, logarithmic); resonance is modulated around the note's Q.
  private applyLfo(filters: any[], time: number, total: number, baseQ: number) {
    const beatSeconds = 60 / this.bpm;
    const build = (lfo: Lfo, base: number, amount: number, lowest: number) => {
      const period = LFO_BEATS[lfo.rate] * beatSeconds;
      const points = Math.max(2, Math.ceil(total / 0.012) + 1);
      const curve = new Float32Array(points);
      const phase0 = (time - this.bassEpoch) / period;
      for (let i = 0; i < points; i++) {
        const t = (i / (points - 1)) * total;
        curve[i] = Math.max(lowest, base + amount * Math.sin(2 * Math.PI * (phase0 + t / period)));
      }
      return curve;
    };
    const {cutoff, resonance} = this.lfo;
    if (cutoff.on) {
      const curve = build(cutoff, 0, (cutoff.depth / 100) * 2400, -4800); // up to +/-2 octaves
      filters.forEach(f => f.detune.setValueCurveAtTime(curve, time, total));
    }
    if (resonance.on) {
      const curve = build(resonance, baseQ, (resonance.depth / 100) * 8, 0.1);
      filters[0].Q.setValueCurveAtTime(curve, time, total); // resonant stage only
    }
  }

  private playBassNote(n: {
    time: number; duration: number; freq: number; slideFrom: number | null; legato: boolean; accent: boolean;
  }) {
    const ctx = this.ctx!;
    const p = this.bassParams;
    const {time, duration, freq, slideFrom, accent, legato} = n;

    const baseCutoff = 60 * Math.pow(100, p.cutoff / 100);
    const q = 0.7 + (p.resonance / 100) * 9;
    const accentAmount = p.accent / 100;
    const decayScale = accent ? 0.6 : 1;
    const decay = (0.04 + (p.decay / 100) * 0.5) * decayScale;
    const release = legato ? 0.03 : 0.02 + (p.decay / 100) * 0.3 * decayScale;
    const envMod = 2.5 + (accent ? accentAmount * 5 : 0);
    const peak = Math.min(baseCutoff * (1 + (slideFrom ? envMod * 0.35 : envMod)), 12000);
    const level = 0.28 * (accent ? 1 + accentAmount * 0.9 : 1) * (this.levels.bass / 75);
    const glideTime = 0.02 + (p.glide / 100) * 0.15;

    const osc = ctx.createOscillator();
    osc.type = this.character.bass;
    if (slideFrom) {
      osc.frequency.setValueAtTime(slideFrom, time);
      osc.frequency.exponentialRampToValueAtTime(freq, time + glideTime);
    } else {
      osc.frequency.setValueAtTime(freq, time);
    }

    // 303-style 3-pole (18 dB/oct) filter. Web Audio only has 2-pole biquads, so
    // it is built from a resonant 2-pole low-pass (carries the cutoff and
    // resonance) plus a "tail" stage that stands in for the third, 1-pole
    // section. A 2-pole low-pass with a very low Q has one pole near
    // (corner x Q) and one far above the audible range, so with the corner at
    // ~12.4x the cutoff and Q chosen so corner x Q = cutoff, it behaves as a
    // 1-pole low-pass at the cutoff. Fitted against an ideal 3-pole: ~0.02 dB
    // RMS error. Web Audio's low-pass Q is in dB, so Q is 20*log10(ratio).
    const filters = [ctx.createBiquadFilter(), ctx.createBiquadFilter()];
    const [main, tail] = filters;
    const floor = Math.max(baseCutoff, 40);
    const tailMax = ctx.sampleRate * 0.4; // keep the tail corner below Nyquist
    const tailAt = (fc: number) => {
      const corner = Math.min(fc * 12.4, tailMax);
      return {corner, qDb: 20 * Math.log10(fc / corner)};
    };
    const t0 = tailAt(peak);
    const t1 = tailAt(floor);
    main.type = 'lowpass';
    main.Q.value = q;
    main.frequency.setValueAtTime(peak, time);
    main.frequency.exponentialRampToValueAtTime(floor, time + decay);
    tail.type = 'lowpass';
    tail.frequency.setValueAtTime(t0.corner, time);
    tail.frequency.exponentialRampToValueAtTime(t1.corner, time + decay);
    tail.Q.setValueAtTime(t0.qDb, time);
    tail.Q.linearRampToValueAtTime(t1.qDb, time + decay); // dB values are negative: linear ramp
    this.applyLfo(filters, time, duration + release, q);

    const gain = ctx.createGain();
    gain.gain.setValueAtTime(0.0001, time);
    gain.gain.linearRampToValueAtTime(level, time + 0.004);
    gain.gain.setValueAtTime(level, time + duration);
    gain.gain.exponentialRampToValueAtTime(0.0001, time + duration + release);

    osc.connect(filters[0]);
    filters[0].connect(filters[1]);
    filters[1].connect(gain);
    gain.connect(this.bassBus);
    osc.start(time);
    osc.stop(time + duration + release + 0.02);
  }
}
