import * as Haptics from 'expo-haptics';
import {StatusBar} from 'expo-status-bar';
import {useEffect, useReducer, useRef, useState} from 'react';
import {Image, Modal, Pressable, SafeAreaView, ScrollView, StyleSheet, Text, View, useWindowDimensions} from 'react-native';
import spec from './spec/step-sequencer.spec.json';
import {SequencerEngine, type LfoTarget} from './src/audio/engine';
import {
  BASS_GENRES, DRUM_GENRES, STEPS, TRACK_IDS, emptyBass, parseBassPattern, parseDrumPattern, type TrackId
} from './src/audio/patterns';
import {randomBassPattern, randomDrumPattern} from './src/audio/randomize';
import {Fader} from './src/ui/Fader';
import {Knob} from './src/ui/Knob';
import {engraved, shadow} from './src/ui/skin';
import {C, DISPLAY_FONT, VELOCITY_COLOR} from './src/ui/theme';
import {useFonts, PirataOne_400Regular} from '@expo-google-fonts/pirata-one';

type Sel = TrackId | 'bass';
type Page = 'step' | 'sound' | 'fx' | 'mix';

// Genre band colours from the spec (genres.drums[].theme)
const GENRE_COLOR: Record<string, {band: string; ink: string}> = Object.fromEntries(
  (spec.genres.drums as any[]).map(g => [g.id, {band: g.theme?.band ?? C.paper, ink: g.theme?.headerInk ?? C.onDark}])
);

const PADS: {id: Sel; label: string}[] = [
  {id: 'kick', label: 'KICK'},
  {id: 'snare', label: 'SNARE'},
  {id: 'openHat', label: 'OPEN'},
  {id: 'closedHat', label: 'CLOSED'},
  {id: 'bass', label: 'BASS'}
];
const NOTE_NAMES = ['C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#', 'A', 'A#', 'B'];
const noteName = (n: number) => `${NOTE_NAMES[n % 12]}${2 + Math.floor(n / 12)}`;
const TUNE_STOPS = [0, 16, 34, 50, 66, 84, 100];
const SPEED_STOPS = [0, 33, 67, 100];
const SPEED_LABELS = ['1/16', '1/8', '1/4', '1'];
const DELAY_STOPS = [0, 33, 67, 100];
const DELAY_LABELS = ['1/16', '1/8', '.1/8', '1/4'];
const GAP = 8;
const CHARACTER_STOPS = [0, 100]; // two positions: first / second
// LFO speeds, tempo-synced: [button label, spoken description]
const LFO_RATES: [string, string][] = [
  ['SLOW', 'one cycle per bar'],
  ['MED', 'one cycle per 2 beats'],
  ['FAST', 'one cycle per beat']
];

const tap = () => {
  try {
    Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Light);
  } catch {
    /* haptics unavailable (web) */
  }
};

function PaperTex({radius = 10}: {radius?: number}) {
  return (
    <Image source={require('./assets/paper-texture.png')} resizeMode="stretch" pointerEvents="none"
      accessibilityElementsHidden importantForAccessibility="no-hide-descendants"
      style={[StyleSheet.absoluteFill, {borderRadius: radius, opacity: 0.9}]} />
  );
}

function Btn({label, on, onPress, a11y, style}: {label: string; on?: boolean; onPress: () => void; a11y?: string; style?: object}) {
  return (
    <Pressable accessibilityRole="button" accessibilityLabel={a11y ?? label} accessibilityState={{selected: !!on}}
      onPress={() => { tap(); onPress(); }} style={({pressed}) => [s.btn, on && s.btnOn, pressed && s.pressed, style]}>
      <PaperTex radius={8} />
      <Text style={[s.btnText, on && s.btnTextOn]}>{label}</Text>
    </Pressable>
  );
}

export default function App() {
  const engine = useRef(new SequencerEngine()).current;
  const [, bump] = useReducer((n: number) => n + 1, 0);
  const [sel, setSel] = useState<Sel>('kick');
  const [page, setPage] = useState<Page>('step');
  const [sheet, setSheet] = useState(false);
  const [genre, setGenre] = useState('house');
  const [bassGenre, setBassGenre] = useState('acid');
  const [cleared, setCleared] = useState({drums: false, bass: false}); // pattern name shows None after CLEAR
  const brush = 3; // new hits start at level 3; double-tap a pad to cycle its velocity
  const [selStep, setSelStep] = useState(0);
  const [playing, setPlaying] = useState(false);
  const [steps, setSteps] = useState<[number, number]>([-1, -1]);

  useEffect(() => {
    engine.onStep = (d, b) => setSteps([d, b]);
    return () => engine.stop();
  }, [engine]);

  const edit = (fn: () => void, after?: () => void) => {
    fn();
    after?.();
    bump();
  };

  const isBass = sel === 'bass';
  const pg: Page = page === 'step' && !isBass ? 'sound' : page; // STEP (note editing) is bass-only
  const [drumStep, bassStep] = steps;
  const playhead = isBass ? bassStep : drumStep;

  const togglePlay = async () => {
    tap();
    if (engine.playing) {
      engine.stop();
      setPlaying(false);
    } else {
      await engine.play();
      setPlaying(true);
    }
  };

  const pickGenre = (id: string) => {
    if (isBass) {
      edit(() => { engine.bass = parseBassPattern(BASS_GENRES.find(x => x.id === id)!.pattern); });
      setBassGenre(id);
      setCleared(c => ({...c, bass: false}));
    } else {
      const g = DRUM_GENRES.find(x => x.id === id)!;
      edit(() => { engine.pattern = parseDrumPattern(g.pattern); engine.setBpm(g.bpm); });
      setGenre(id);
      setCleared(c => ({...c, drums: false}));
    }
  };

  const pressPad = (id: Sel) => {
    tap();
    setSel(id);
    if (id === 'bass') engine.auditionBass(engine.bass[selStep]?.note ?? 0);
    else engine.audition(id, brush);
  };

  // Double-tap a drum pad to cycle its velocity 1 > 2 > 3 > 4 > 1.
  // The first tap toggles the hit as usual; a second quick tap on the same pad
  // restores it and moves it up one level.
  const lastTap = useRef({sel: '', step: -1, time: 0, prev: 0});
  const pressStep = (i: number) => {
    tap();
    if (!isBass) {
      const track = sel as TrackId;
      const now = Date.now();
      const last = lastTap.current;
      const prev = engine.pattern[track][i];
      const isDouble = last.sel === track && last.step === i && now - last.time < 500;
      let next: number;
      if (isDouble) {
        const base = last.prev > 0 ? last.prev : brush; // level the first tap produced or removed
        next = (base % 4) + 1;
        lastTap.current = {sel: '', step: -1, time: 0, prev: 0};
      } else {
        next = prev > 0 ? 0 : brush; // tap an active hit to remove it; tap an empty pad to add one
        lastTap.current = {sel: track, step: i, time: now, prev};
      }
      edit(() => {
        const row = engine.pattern[track].slice();
        row[i] = next;
        engine.pattern = {...engine.pattern, [track]: row};
      });
      if (!engine.playing && next > 0) engine.audition(track, next);
      return;
    }
    const b = engine.bass[i];
    if (b.on && selStep === i) {
      setBass(i, {on: false});
    } else {
      if (!b.on) setBass(i, {on: true});
      setSelStep(i);
      engine.auditionBass(b.note, b.accent);
    }
  };

  const setBass = (i: number, changes: Partial<(typeof engine.bass)[number]>) =>
    edit(() => { engine.bass = engine.bass.map((b, j) => (j === i ? {...b, ...changes} : b)); });

  const random = () =>
    edit(() => {
      if (isBass) {
        const next = randomBassPattern(bassGenre);
        if (next) { engine.bass = next; setCleared(c => ({...c, bass: false})); }
      } else {
        const next = randomDrumPattern(cleared.drums ? 'none' : genre);
        if (next) { engine.pattern = next; setCleared(c => ({...c, drums: false})); }
      }
    });
  const clear = () =>
    edit(() => {
      setCleared(c => (isBass ? {...c, bass: true} : {...c, drums: true}));
      if (isBass) engine.bass = emptyBass();
      else engine.pattern = parseDrumPattern(DRUM_GENRES[0].pattern); // Free play = all four drum tracks empty
    });

  const curPatternLabel = (isBass ? cleared.bass : cleared.drums) ? 'None' : isBass
    ? BASS_GENRES.find(g => g.id === bassGenre)!.label
    : DRUM_GENRES.find(g => g.id === genre)!.label;

  // Size the 4x4 pad grid to the screen so it fits without scrolling.
  const [fontsLoaded] = useFonts({PirataOne_400Regular});
  const {width, height} = useWindowDimensions();
  const colW = Math.min(width, 480);
  const cellW = Math.floor((colW - 32 - GAP * 3) / 4);
  const cellH = Math.max(46, Math.min(90, Math.floor((height - 504) / 4)));

  const fx = engine.fx;
  const bp = engine.bassParams;
  const fxKnob = (key: keyof typeof fx, label: string, def: number, snap?: number[], display?: string) => (
    <Knob key={key} label={label} accent={C.onDark} value={fx[key]} defaultValue={def} snap={snap} display={display}
      onChange={v => edit(() => (fx[key] = v), () => engine.applyFx())} />
  );
  const bassKnob = (key: keyof typeof bp, label: string, def: number, snap?: number[], display?: string) => (
    <Knob key={key} label={label} value={bp[key]} defaultValue={def} snap={snap} display={display}
      onChange={v => edit(() => (bp[key] = v))} />
  );
  const group = isBass ? 'bass' : 'drums';
  const accent = isBass ? C.bass : C.led;
  const tint = isBass ? C.bassTint : C.drumTint; // device-specific regions use this background
  const sendKnob = (kind: 'reverb' | 'delay') => (
    <Knob label="Send" accent={accent} value={engine.sends[group][kind]} defaultValue={kind === 'reverb' ? (isBass ? 0 : 30) : (isBass ? 30 : 0)}
      onChange={v => edit(() => (engine.sends[group][kind] = v), () => engine.applyFx())} />
  );
  // One filter control plus its optional LFO (off / slow / medium / fast) and depth.
  const lfoColumn = (key: LfoTarget, label: string, value: number, def: number, set: (v: number) => void) => {
    const l = engine.lfo[key];
    return (
      <View style={s.lfoCol} key={key}>
        <View style={s.lfoKnobs}>
          <Knob label={label} accent={accent} value={value} defaultValue={def} onChange={v => edit(() => set(v))} />
          {l.on && (
            <Knob label="Depth" accent={accent} value={l.depth} defaultValue={50}
              onChange={v => edit(() => (l.depth = v))} />
          )}
        </View>
        <View style={[s.lfoRates, !l.on && s.lfoRatesOff]}>
          <Pressable accessibilityRole="switch" accessibilityLabel={`${label} LFO`} accessibilityState={{checked: l.on}}
            onPress={() => { tap(); edit(() => (l.on = !l.on)); }} style={[s.rate, l.on && s.rateOn]}>
            <Text style={[s.rateText, l.on && s.rateTextOn]}>LFO</Text>
          </Pressable>
          {l.on && (
            <View style={s.rateGroup} accessibilityRole="radiogroup" accessibilityLabel={`${label} LFO speed`}>
              {LFO_RATES.map(([name, spoken], i) => {
                const on = l.rate === i;
                return (
                  <Pressable key={name} accessibilityRole="radio" accessibilityLabel={`${label} LFO ${name.toLowerCase()}, ${spoken}`}
                    accessibilityState={{selected: on}}
                    onPress={() => { tap(); edit(() => (l.rate = i as 0 | 1 | 2)); }} style={[s.rate, on && s.rateSpeedOn]}>
                    <Text style={[s.rateText, on && s.rateTextOn]}>{name}</Text>
                  </Pressable>
                );
              })}
            </View>
          )}
        </View>
      </View>
    );
  };
  const drum = isBass ? null : engine.tweaks[sel as TrackId];
  const cur = engine.bass[selStep];

  return (
    <View style={s.root}>
    <Image source={require('./assets/swamp-bg.png')} resizeMode="stretch" pointerEvents="none"
      accessibilityElementsHidden importantForAccessibility="no-hide-descendants"
      style={[s.texture, {width, height}]} />
    <SafeAreaView style={s.safe}>
      <StatusBar style="dark" />
      <ScrollView contentContainerStyle={s.scroll} bounces={false}>
        <View style={[s.col, {width: colW}]}>
          {/* Header */}
          <View style={s.header}>
            <Text style={s.model}>AciDruid</Text>
            <Pressable accessibilityRole="button" accessibilityLabel={`Pattern: ${curPatternLabel}. Change pattern`}
              onPress={() => { tap(); setSheet(true); }} style={({pressed}) => [s.pattern, pressed && s.pressed]}>
              <Text style={s.patternLabel}>PATTERN</Text>
              <Text style={s.patternName} numberOfLines={1}>{curPatternLabel} ▾</Text>
            </Pressable>
          </View>

          {/* Instrument pads: select + trigger */}
          <View style={s.pads}>
            {PADS.map(p => {
              const active = sel === p.id;
              const row = p.id === 'bass' ? engine.bass.map(b => (b.on ? 1 : 0)) : engine.pattern[p.id];
              return (
                <Pressable key={p.id} accessibilityRole="button" accessibilityLabel={`${p.label} instrument`}
                  accessibilityState={{selected: active}} onPress={() => pressPad(p.id)}
                  style={({pressed}) => [s.pad, active && s.padOn, engine.mutes[p.id] && s.padMuted, pressed && s.pressed]}>
                  <PaperTex />
                  <View style={[s.led, active && (p.id === 'bass' ? s.ledBass : s.ledOn)]} />
                  {engine.mutes[p.id] && <Text style={s.mutedBadge}>M</Text>}
                  <Text style={[s.padText, active && s.padTextOn]}>{p.id === 'snare' && engine.snareKind === 'clap' ? 'CLAP' : p.label}</Text>
                  <View style={s.mini}>
                    {row.map((v, i) => (
                      <View key={i} style={[s.miniDot, v > 0 && (active ? (p.id === 'bass' ? s.miniDotOnBass : s.miniDotOnSel) : s.miniDotOn)]} />
                    ))}
                  </View>
                </Pressable>
              );
            })}
          </View>

          {pg !== 'fx' && pg !== 'mix' && (
            <>
          {/* 4x4 step pads: each row is one beat */}
          <View style={s.grid} accessibilityLabel={`${isBass ? 'Bass' : sel} steps`}>
            {[0, 1, 2, 3].map(r => (
              <View key={r} style={s.gridRow}>
                {[0, 1, 2, 3].map(c => {
                  const i = r * 4 + c;
                  const v = isBass ? (engine.bass[i].on ? 4 : 0) : engine.pattern[sel as TrackId][i];
                  const accentStep = isBass && engine.bass[i].on && engine.bass[i].accent;
                  return (
                    <Pressable key={i} accessibilityRole="button"
                      accessibilityLabel={`Step ${i + 1}${isBass && engine.bass[i].on ? ` ${noteName(engine.bass[i].note)}` : ''}`}
                      accessibilityState={{selected: v > 0}}
                      onPress={() => pressStep(i)}
                      style={({pressed}) => [
                        s.step, {width: cellW, height: cellH}, r % 2 === 0 ? s.stepA : s.stepB,
                        v > 0 && {backgroundColor: isBass ? C.bass : VELOCITY_COLOR[v], boxShadow: shadow.lit(isBass ? C.bass : VELOCITY_COLOR[v])},
                        accentStep && {backgroundColor: C.bassAccent, boxShadow: shadow.lit(C.bassAccent)},
                        isBass && selStep === i && s.stepSel,
                        playhead === i && s.stepNow,
                        pressed && s.pressed
                      ]}>
                      <PaperTex />
                      <Text style={s.stepNum}>{i + 1}</Text>
                      {!isBass && v > 0 && (
                        <View style={s.velBars} accessibilityLabel={`Velocity ${v}`}>
                          {[1, 2, 3, 4].map(n => <View key={n} style={[s.velBar, n <= v && s.velBarOn]} />)}
                        </View>
                      )}
                      {isBass && engine.bass[i].on && <Text style={s.stepNote}>{noteName(engine.bass[i].note)}</Text>}
                      {isBass && engine.bass[i].glide && <Text style={s.stepGlide}>~</Text>}
                    </Pressable>
                  );
                })}
              </View>
            ))}
          </View>

            </>
          )}

          {pg === 'mix' && (
            <View style={s.mix}>
              <View style={s.strips}>
                {PADS.map(p => {
                  const c = p.id;
                  const muteOn = engine.mutes[c];
                  const col = c === 'bass' ? C.bass : C.led;
                  return (
                    <View key={c} style={s.strip}>
                      <Text style={s.stripLabel} numberOfLines={1}>{c === 'snare' && engine.snareKind === 'clap' ? 'CLAP' : p.label}</Text>
                      <Fader label={p.label} accent={col} value={engine.levels[c]} dim={muteOn}
                        onChange={v => edit(() => (engine.levels[c] = v))} />
                      <Pressable accessibilityRole="button" accessibilityLabel={`Mute ${p.label}`} accessibilityState={{selected: muteOn}}
                        onPress={() => { tap(); edit(() => (engine.mutes[c] = !muteOn)); }}
                        style={({pressed}) => [s.muteBtn, muteOn && {backgroundColor: col, borderColor: col}, pressed && s.pressed]}>
                        <Text style={[s.muteText, muteOn && s.muteTextOn]}>M</Text>
                      </Pressable>
                    </View>
                  );
                })}
                <View style={s.stripDivider} />
                <View style={s.strip}>
                  <Text style={s.stripLabel}>REVERB</Text>
                  <Fader label="Reverb return" accent={C.paper} defaultValue={67} value={fx.reverbLevel}
                    onChange={v => edit(() => (fx.reverbLevel = v), () => engine.applyFx())} />
                  <Text style={s.stripTag}>RTN</Text>
                </View>
                <View style={s.strip}>
                  <Text style={s.stripLabel}>DELAY</Text>
                  <Fader label="Delay return" accent={C.paper} defaultValue={67} value={fx.delayLevel}
                    onChange={v => edit(() => (fx.delayLevel = v), () => engine.applyFx())} />
                  <Text style={s.stripTag}>RTN</Text>
                </View>
                <View style={s.strip}>
                  <Text style={s.stripLabel}>MASTER</Text>
                  <Fader label="Master" accent={C.paper} value={engine.masterLevel}
                    onChange={v => edit(() => (engine.masterLevel = v), () => engine.applyFx())} />
                  <Text style={s.stripTag}>OUT</Text>
                </View>
              </View>
              <Text style={s.mixHint}>Drag a fader to set the level. Double-tap to reset. M mutes a channel.</Text>
            </View>
          )}

          {pg === 'fx' && (
            <View style={s.fxView}>
              {/* Filter: drums = whole drum stack; bass = its own synth filter */}
              <View style={[s.card, {borderLeftColor: accent, backgroundColor: tint}]}>
                <View style={s.cardHead}>
                  <Text style={s.cardTitle}>{isBass ? 'BASS FILTER' : 'DRUM FILTER'}</Text>
                  <Text style={s.cardSub}>{isBass ? 'bass synth only' : 'whole drum stack'}</Text>
                </View>
                <View style={s.cardBody}>
                  {!isBass && (
                    <View style={s.types}>
                      {(['lowpass', 'highpass', 'bandpass'] as const).map(t => (
                        <Btn key={t} label={t.replace('pass', '').toUpperCase()} on={engine.filter.type === t}
                          onPress={() => edit(() => (engine.filter.type = t), () => engine.applyFilter())} />
                      ))}
                    </View>
                  )}
                  {isBass ? (
                    <View style={s.lfoCols}>
                      {lfoColumn('cutoff', 'Cutoff', bp.cutoff, 40, v => (bp.cutoff = v))}
                      {lfoColumn('resonance', 'Reso', bp.resonance, 60, v => (bp.resonance = v))}
                    </View>
                  ) : (
                    <>
                      <Knob label="Cutoff" accent={accent} value={engine.filter.cutoff} defaultValue={100}
                        onChange={v => edit(() => (engine.filter.cutoff = v), () => engine.applyFilter())} />
                      <Knob label="Reso" accent={accent} value={engine.filter.resonance} defaultValue={10}
                        onChange={v => edit(() => (engine.filter.resonance = v), () => engine.applyFilter())} />
                    </>
                  )}
                </View>
              </View>

              {/* Reverb: this instrument's send + the shared bus */}
              <View style={[s.card, {borderLeftColor: accent}]}>
                <View style={s.cardHead}>
                  <Text style={s.cardTitle}>REVERB</Text>
                  <Text style={s.cardSub}>send from {isBass ? 'bass' : 'drums'} · bus shared</Text>
                </View>
                <View style={s.cardBody}>
                  <View style={[s.sendBlock, {backgroundColor: tint}]}>{sendKnob('reverb')}</View>
                  <View style={s.divider} />
                  {fxKnob('reverbSize', 'Size', 40)}
                </View>
              </View>

              {/* Delay */}
              <View style={[s.card, {borderLeftColor: accent}]}>
                <View style={s.cardHead}>
                  <Text style={s.cardTitle}>DELAY</Text>
                  <Text style={s.cardSub}>send from {isBass ? 'bass' : 'drums'} · bus shared</Text>
                </View>
                <View style={s.cardBody}>
                  <View style={[s.sendBlock, {backgroundColor: tint}]}>{sendKnob('delay')}</View>
                  <View style={s.divider} />
                  {fxKnob('delayTime', 'Time', 67, DELAY_STOPS, DELAY_LABELS[DELAY_STOPS.indexOf(fx.delayTime)])}
                  {fxKnob('delayFeedback', 'Fdbk', 35)}
                </View>
              </View>
            </View>
          )}

          {/* Page tabs */}
          <View style={s.pageTabs} accessibilityRole="tablist">
            {(([['step', 'STEP'], ['sound', 'SOUND'], ['fx', 'FX'], ['mix', 'MIX']] as [Page, string][]).filter(([id]) => id !== 'step' || isBass)).map(([id, label]) => (
              <Btn key={id} label={label} on={pg === id} onPress={() => setPage(id)} style={s.pageTab} />
            ))}
          </View>

          {pg !== 'fx' && pg !== 'mix' && (
            <>
          {/* Context panel */}
          <View style={s.panel}>
            <ScrollView contentContainerStyle={s.panelBody}>
              {pg === 'step' && isBass && (
                <View style={s.panelCol}>
                  <Text style={s.h}>Step {selStep + 1} · {cur.on ? noteName(cur.note) : 'off'}</Text>
                  <View style={s.panelRow}>
                    <Btn label="−12" a11y="Down an octave" onPress={() => { const n = Math.max(0, cur.note - 12); setBass(selStep, {note: n}); engine.auditionBass(n, cur.accent); }} />
                    <Btn label="▼" a11y="Lower note" onPress={() => { const n = Math.max(0, cur.note - 1); setBass(selStep, {note: n}); engine.auditionBass(n, cur.accent); }} />
                    <Btn label="▲" a11y="Raise note" onPress={() => { const n = Math.min(24, cur.note + 1); setBass(selStep, {note: n}); engine.auditionBass(n, cur.accent); }} />
                    <Btn label="+12" a11y="Up an octave" onPress={() => { const n = Math.min(24, cur.note + 12); setBass(selStep, {note: n}); engine.auditionBass(n, cur.accent); }} />
                  </View>
                  <View style={s.panelRow}>
                    <Btn label="ACCENT" on={cur.accent} onPress={() => setBass(selStep, {accent: !cur.accent})} />
                    <Btn label="GLIDE" on={cur.glide} onPress={() => setBass(selStep, {glide: !cur.glide})} />
                  </View>
                </View>
              )}
              {pg === 'sound' && !isBass && drum && (
                <View style={s.knobs}>
                  <Knob label="Tune" value={drum.tune} onChange={v => edit(() => (drum.tune = v))} />
                  <Knob label="Decay" value={drum.decay} onChange={v => edit(() => (drum.decay = v))} />
                  <Knob label="Character" snap={CHARACTER_STOPS} defaultValue={0}
                    value={engine.character.drums === 'r70' ? 100 : 0} display={engine.character.drums === 'r70' ? 'R-70' : 'ORIGINAL'}
                    onChange={v => edit(() => (engine.character.drums = v === 100 ? 'r70' : 'original'), () => bump())} />
                  {sel === 'snare' && (
                    <Btn label={engine.snareKind === 'clap' ? 'SNARE' : 'CLAP'}
                      a11y={engine.snareKind === 'clap' ? 'Switch to snare voice' : 'Switch to clap voice'}
                      onPress={() => edit(() => { engine.snareKind = engine.snareKind === 'clap' ? 'snare' : 'clap'; })} />
                  )}
                </View>
              )}
              {pg === 'sound' && isBass && (
                <View style={s.knobs}>
                  {bassKnob('tune', 'Tune', 50, TUNE_STOPS, `${TUNE_STOPS.indexOf(bp.tune) - 3 >= 0 ? '+' : ''}${TUNE_STOPS.indexOf(bp.tune) - 3} st`)}
                  {bassKnob('speed', 'Speed', 0, SPEED_STOPS, SPEED_LABELS[SPEED_STOPS.indexOf(bp.speed)])}
                  {bassKnob('decay', 'Decay', 40)}
                  {bassKnob('accent', 'Accent', 60)}
                  {bassKnob('glide', 'Glide', 40)}
                  <Knob label="Character" snap={CHARACTER_STOPS} defaultValue={0}
                    value={engine.character.bass === 'square' ? 100 : 0} display={engine.character.bass === 'square' ? 'SQUARE' : 'SAW'}
                    onChange={v => edit(() => (engine.character.bass = v === 100 ? 'square' : 'sawtooth'))} />
                </View>
              )}
            </ScrollView>
          </View>

            </>
          )}

          {/* Transport */}
          <View style={s.transport}>
            <Pressable accessibilityRole="button" accessibilityLabel={playing ? 'Stop' : 'Play'} onPress={togglePlay}
              style={({pressed}) => [s.play, playing && s.playOn, pressed && s.pressed]}>
              <Text style={s.playText}>{playing ? '■  STOP' : '▶  PLAY'}</Text>
            </Pressable>
            <View style={s.tempo}>
              <Pressable accessibilityRole="button" accessibilityLabel="Slower" style={s.tempoBtn}
                onPress={() => { tap(); edit(() => engine.setBpm(engine.bpm - 1)); }}><Text style={s.playText}>−</Text></Pressable>
              <View style={s.bpmBox}>
                <Text style={s.bpm}>{engine.bpm}</Text>
                <Text style={s.bpmLabel}>BPM</Text>
              </View>
              <Pressable accessibilityRole="button" accessibilityLabel="Faster" style={s.tempoBtn}
                onPress={() => { tap(); edit(() => engine.setBpm(engine.bpm + 1)); }}><Text style={s.playText}>+</Text></Pressable>
            </View>
          </View>
        </View>
      </ScrollView>
      <Modal visible={sheet} transparent animationType="slide" onRequestClose={() => setSheet(false)}>
        <Pressable style={s.backdrop} accessibilityLabel="Close pattern list" onPress={() => setSheet(false)}>
          <Pressable style={[s.sheet, {width: colW}]} onPress={() => {}}>
            <View style={s.sheetHead}>
              <Text style={s.sheetTitle}>{isBass ? 'Bass pattern' : 'Drum pattern'}</Text>
              <Btn label="DONE" onPress={() => setSheet(false)} />
            </View>
            <View style={s.sheetTools}>
              <Btn label="RANDOM" a11y="Random pattern" style={s.tool} onPress={random} />
              <Btn label="CLEAR" a11y="Clear pattern" style={s.tool} onPress={clear} />
            </View>
            <View style={s.tiles}>
              {(isBass ? BASS_GENRES : DRUM_GENRES).map(g => {
                const active = !(isBass ? cleared.bass : cleared.drums) && (isBass ? bassGenre : genre) === g.id;
                const color = !isBass && GENRE_COLOR[g.id] ? GENRE_COLOR[g.id] : {band: C.paper, ink: C.onDark};
                return (
                  <Pressable key={g.id} accessibilityRole="button" accessibilityLabel={g.label}
                    accessibilityState={{selected: active}}
                    onPress={() => { tap(); pickGenre(g.id); setSheet(false); }}
                    style={({pressed}) => [s.tile, {backgroundColor: color.band}, active && s.tileOn, pressed && s.pressed]}>
                    <Text style={[s.tileName, {color: color.ink}]}>{g.label}</Text>
                    {!isBass && <Text style={[s.tileBpm, {color: color.ink}]}>{(g as (typeof DRUM_GENRES)[number]).bpm} BPM</Text>}
                  </Pressable>
                );
              })}
            </View>
          </Pressable>
        </Pressable>
      </Modal>
    </SafeAreaView>
    </View>
  );
}

const s = StyleSheet.create({
  root: {flex: 1, backgroundColor: C.ink},
  safe: {flex: 1},
  texture: {position: 'absolute', top: 0, left: 0},
  scroll: {alignItems: 'center', paddingBottom: 16},
  col: {paddingHorizontal: 16, gap: GAP, paddingTop: 8},
  pressed: {transform: [{translateY: 3}], boxShadow: shadow.pressed},

  header: {flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between'},
  model: {fontFamily: DISPLAY_FONT, fontSize: 30, letterSpacing: 2, color: C.paper, ...engraved},
  pattern: {backgroundColor: C.paper, borderWidth: 2, borderColor: C.line, borderRadius: 10, paddingVertical: 6, paddingHorizontal: 14, minWidth: 150, maxWidth: 220, boxShadow: shadow.raisedDark},
  patternLabel: {fontSize: 9, fontWeight: '800', letterSpacing: 1.4, color: C.ledSoft},
  patternName: {fontFamily: DISPLAY_FONT, fontSize: 18, color: C.onDark},
  sheetTools: {flexDirection: 'row', gap: 8},
  tool: {flex: 1},
  hint: {alignSelf: 'center', fontSize: 11, fontWeight: '700', color: C.help, textTransform: 'uppercase', letterSpacing: 1},
  backdrop: {flex: 1, backgroundColor: 'rgba(0,0,0,0.45)', justifyContent: 'flex-end', alignItems: 'center'},
  sheet: {backgroundColor: C.ink, borderWidth: 2, borderColor: C.line, borderTopLeftRadius: 20, borderTopRightRadius: 20, padding: 16, gap: 12, paddingBottom: 32, boxShadow: shadow.sheet},
  mix: {backgroundColor: C.panel, borderRadius: 12, borderWidth: 2, borderColor: C.ctlBorder, padding: 8, gap: 6, boxShadow: shadow.recessed},
  strips: {flexDirection: 'row', alignItems: 'flex-start', justifyContent: 'space-between'},
  strip: {alignItems: 'center', gap: 4, width: 40},
  stripLabel: {fontSize: 8, fontWeight: '800', letterSpacing: 0.4, color: C.label, userSelect: 'none'},
  stripTag: {fontSize: 8, fontWeight: '700', color: C.help, userSelect: 'none'},
  stripDivider: {width: 1, alignSelf: 'stretch', backgroundColor: C.ctlBorder, marginHorizontal: 2},
  muteBtn: {width: 34, height: 34, borderRadius: 8, borderWidth: 2, borderColor: C.ctlBorder, backgroundColor: C.ctl, alignItems: 'center', justifyContent: 'center', boxShadow: shadow.raised},
  muteText: {fontWeight: '800', fontSize: 13, color: C.paper, userSelect: 'none'},
  muteTextOn: {color: C.onDark},
  mixHint: {fontSize: 10, color: C.help, textAlign: 'center', userSelect: 'none'},
  sheetHead: {flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between'},
  sheetTitle: {fontFamily: DISPLAY_FONT, fontSize: 22, color: C.paper},
  tiles: {flexDirection: 'row', flexWrap: 'wrap', gap: 8},
  tile: {width: '31.5%', height: 76, borderRadius: 12, padding: 10, justifyContent: 'space-between', borderWidth: 2, borderColor: C.line, boxShadow: shadow.raisedDark},
  tileOn: {borderWidth: 5},
  tileName: {fontFamily: DISPLAY_FONT, fontSize: 18},
  tileBpm: {fontSize: 11, fontWeight: '700', opacity: 0.85},

  btn: {overflow: 'hidden', backgroundColor: C.ctl, borderColor: C.ctlBorder, borderWidth: 2, borderRadius: 8, minHeight: 36, paddingHorizontal: 12, alignItems: 'center', justifyContent: 'center', boxShadow: shadow.raised},
  btnOn: {backgroundColor: C.paper, borderColor: C.paper, boxShadow: shadow.pressed},
  btnText: {color: C.paper, fontWeight: '700', fontSize: 12, letterSpacing: 0.6, userSelect: 'none'},
  btnTextOn: {color: C.onDark},

  pads: {flexDirection: 'row', gap: 6},
  pad: {overflow: 'hidden', flex: 1, minHeight: 64, backgroundColor: C.ctl, borderRadius: 10, borderWidth: 2, borderColor: C.ctlBorder, alignItems: 'center', justifyContent: 'center', gap: 4, paddingVertical: 6, boxShadow: shadow.raised},
  padMuted: {opacity: 0.5},
  padOn: {backgroundColor: C.paper, borderColor: C.paper, boxShadow: shadow.pressed},
  led: {width: 8, height: 8, borderRadius: 4, backgroundColor: C.beat, boxShadow: 'inset 0px 1px 2px rgba(0,0,0,0.4)'},
  ledOn: {backgroundColor: C.led, boxShadow: shadow.led(C.led)},
  ledBass: {backgroundColor: C.bassAccent, boxShadow: shadow.led(C.bassAccent)},
  mutedBadge: {position: 'absolute', top: 3, right: 5, fontSize: 10, fontWeight: '800', color: C.led, userSelect: 'none'},
  padText: {fontSize: 10, fontWeight: '800', letterSpacing: 0.8, color: C.paper},
  padTextOn: {color: C.onDark},
  mini: {flexDirection: 'row', flexWrap: 'wrap', width: 28, gap: 1},
  miniDot: {width: 6, height: 2, backgroundColor: C.beat},
  miniDotOn: {backgroundColor: C.paper},
  miniDotOnSel: {backgroundColor: C.led},
  miniDotOnBass: {backgroundColor: C.bassAccent},

  grid: {gap: GAP},
  gridRow: {flexDirection: 'row', gap: GAP},
  step: {overflow: 'hidden', borderWidth: 2, borderColor: C.line, borderRadius: 10, alignItems: 'center', justifyContent: 'center', boxShadow: shadow.raisedDark},
  stepA: {backgroundColor: C.stepA},
  stepB: {backgroundColor: C.stepB},
  stepSel: {borderWidth: 4, borderColor: C.paper},
  stepNow: {borderWidth: 4, borderColor: C.current},
  velBars: {position: 'absolute', bottom: 6, flexDirection: 'row', gap: 3},
  velBar: {width: 8, height: 5, borderRadius: 2, backgroundColor: 'rgba(0,0,0,0.15)'},
  velBarOn: {backgroundColor: C.paper},
  stepNum: {userSelect: 'none', position: 'absolute', top: 4, left: 7, fontSize: 10, fontWeight: '700', color: 'rgba(0,0,0,0.5)'},
  stepNote: {color: C.paper, fontSize: 16, fontWeight: '800'},
  stepGlide: {position: 'absolute', bottom: 2, right: 8, color: C.paper, fontSize: 16, fontWeight: '800'},

  pageTabs: {flexDirection: 'row', gap: 6},
  pageTab: {flex: 1},
  panel: {height: 156, backgroundColor: C.panel, borderRadius: 12, borderWidth: 2, borderColor: C.ctlBorder, boxShadow: shadow.recessed},
  panelBody: {padding: 10, gap: 8},
  panelRow: {flexDirection: 'row', alignItems: 'center', gap: 8, flexWrap: 'wrap'},
  panelCol: {gap: 8},
  knobs: {flexDirection: 'row', flexWrap: 'wrap', gap: 10, alignItems: 'flex-start'},
  fxView: {gap: GAP},
  card: {backgroundColor: C.panel, borderRadius: 12, borderWidth: 2, borderColor: C.ctlBorder, borderLeftWidth: 6, paddingVertical: 8, paddingHorizontal: 10, gap: 4, boxShadow: shadow.recessed},
  cardHead: {flexDirection: 'row', alignItems: 'baseline', justifyContent: 'space-between'},
  cardTitle: {fontFamily: DISPLAY_FONT, fontSize: 16, letterSpacing: 1.2, color: C.paper, userSelect: 'none'},
  cardSub: {fontSize: 10, color: C.help, userSelect: 'none'},
  cardBody: {flexDirection: 'row', alignItems: 'center', gap: 6, flexWrap: 'wrap'},
  types: {gap: 6},
  sendBlock: {borderRadius: 10, paddingHorizontal: 4, paddingVertical: 4},
  lfoCols: {flexDirection: 'row', gap: 12, flex: 1},
  lfoCol: {flex: 1, gap: 4},
  lfoKnobs: {flexDirection: 'row', gap: 2},
  lfoRates: {flexDirection: 'row', gap: 3},
  lfoRatesOff: {width: '25%'},
  rateGroup: {flex: 3, flexDirection: 'row', gap: 3},
  rateSpeedOn: {backgroundColor: C.paper, borderColor: C.paper, boxShadow: shadow.pressed},
  rate: {flex: 1, minHeight: 32, borderRadius: 7, borderWidth: 2, borderColor: C.ctlBorder, backgroundColor: C.ctl, alignItems: 'center', justifyContent: 'center', boxShadow: shadow.raised},
  rateOn: {backgroundColor: C.bass, borderColor: C.bass, boxShadow: shadow.pressed},
  rateText: {fontSize: 9, fontWeight: '800', letterSpacing: 0.3, color: C.paper, userSelect: 'none'},
  rateTextOn: {color: C.onDark},
  divider: {width: 1, alignSelf: 'stretch', backgroundColor: C.ctlBorder, marginHorizontal: 4},
  groupTag: {borderRadius: 8, minHeight: 36, paddingHorizontal: 10, alignItems: 'center', justifyContent: 'center'},
  groupTagText: {color: C.onDark, fontWeight: '800', fontSize: 11, letterSpacing: 1, userSelect: 'none'},
  shared: {borderWidth: 2, borderStyle: 'dashed', borderColor: C.ctlBorder, borderRadius: 10, paddingHorizontal: 8, paddingTop: 4, paddingBottom: 2, gap: 2},
  sharedTag: {fontSize: 9, fontWeight: '800', letterSpacing: 1.2, color: C.help, userSelect: 'none'},
  sharedKnobs: {flexDirection: 'row', gap: 2},
  h: {fontSize: 11, fontWeight: '800', color: C.label, textTransform: 'uppercase', letterSpacing: 1.2},
  vel: {width: 44, height: 44, borderRadius: 8, alignItems: 'center', justifyContent: 'center', borderWidth: 3, borderColor: 'transparent'},
  velOn: {borderColor: C.paper},
  velText: {color: C.onDark, fontWeight: '800', fontSize: 16},

  transport: {flexDirection: 'row', gap: 10, alignItems: 'center'},
  play: {flex: 1, height: 60, backgroundColor: C.paper, borderWidth: 2, borderColor: C.line, borderRadius: 14, alignItems: 'center', justifyContent: 'center', boxShadow: shadow.raisedDark},
  playOn: {backgroundColor: C.current, boxShadow: shadow.lit(C.led)},
  playText: {fontFamily: DISPLAY_FONT, color: C.onDark, fontSize: 24, letterSpacing: 1},
  tempo: {flexDirection: 'row', alignItems: 'center', gap: 6},
  tempoBtn: {width: 46, height: 60, borderRadius: 12, borderWidth: 2, borderColor: C.line, backgroundColor: C.paper, alignItems: 'center', justifyContent: 'center', boxShadow: shadow.raisedDark},
  bpmBox: {alignItems: 'center', minWidth: 52},
  bpm: {fontSize: 24, fontWeight: '800', color: C.paper},
  bpmLabel: {fontSize: 9, fontWeight: '700', letterSpacing: 1.2, color: C.label}
});
