import {useMemo, useRef} from 'react';
import {PanResponder, StyleSheet, Text, View} from 'react-native';
import {shadow} from './skin';
import {C} from './theme';

const MIN_ANGLE = -135;
const MAX_ANGLE = 135;
const DRAG_RANGE_PX = 180;

type Props = {
  label: string; // accessible name and caption
  value: number;
  onChange: (v: number) => void;
  min?: number;
  max?: number;
  defaultValue?: number;
  snap?: number[]; // optional allowed values (detents)
  display?: string; // text under the knob; defaults to the value
  accent?: string; // pointer colour (identifies drums, bass or a shared bus)
};

const clamp = (v: number, lo: number, hi: number) => Math.min(hi, Math.max(lo, v));
const nearest = (stops: number[], v: number) =>
  stops.reduce((best, s) => (Math.abs(s - v) < Math.abs(best - v) ? s : best), stops[0]);

// Drag up/right to increase, down/left to decrease. Double-tap resets.
// Screen readers: swipe up/down to adjust.
export function Knob({label, value, onChange, min = 0, max = 100, defaultValue = 50, snap, display, accent}: Props) {
  const live = useRef({value, onChange, min, max, defaultValue, snap});
  live.current = {value, onChange, min, max, defaultValue, snap};
  const start = useRef(value);
  const lastTap = useRef(0);
  const moved = useRef(false);

  const emit = (raw: number) => {
    const {min: lo, max: hi, snap: stops, onChange: cb, value: cur} = live.current;
    let next = clamp(raw, lo, hi);
    next = stops ? nearest(stops, next) : Math.round(next);
    if (next !== cur) cb(next);
  };

  const pan = useMemo(
    () =>
      PanResponder.create({
        onStartShouldSetPanResponder: () => true,
        onMoveShouldSetPanResponder: () => true,
        onPanResponderTerminationRequest: () => false,
        onPanResponderGrant: () => {
          start.current = live.current.value;
          moved.current = false;
        },
        onPanResponderMove: (_, g) => {
          if (Math.abs(g.dy) + Math.abs(g.dx) > 3) moved.current = true;
          const {min: lo, max: hi} = live.current;
          emit(start.current + ((-g.dy + g.dx) / DRAG_RANGE_PX) * (hi - lo));
        },
        onPanResponderRelease: () => {
          if (moved.current) return;
          // A two-position knob (e.g. Character) flips on a tap.
          const stops = live.current.snap;
          if (stops && stops.length === 2) {
            emit(Math.abs(live.current.value - stops[0]) < Math.abs(live.current.value - stops[1]) ? stops[1] : stops[0]);
            return;
          }
          const now = Date.now();
          if (now - lastTap.current < 350) emit(live.current.defaultValue);
          lastTap.current = now;
        }
      }),
    // eslint-disable-next-line react-hooks/exhaustive-deps
    []
  );

  const pct = (value - min) / (max - min);
  const angle = MIN_ANGLE + pct * (MAX_ANGLE - MIN_ANGLE);
  const step = snap ? 1 : (max - min) / 10;
  const bump = (dir: 1 | -1) => {
    if (snap) {
      const i = snap.indexOf(nearest(snap, value));
      emit(snap[clamp(i + dir, 0, snap.length - 1)]);
    } else emit(value + dir * step);
  };

  return (
    <View
      style={s.wrap}
      accessible
      accessibilityRole="adjustable"
      accessibilityLabel={label}
      accessibilityValue={{min, max, now: value, text: display}}
      accessibilityActions={[{name: 'increment'}, {name: 'decrement'}]}
      onAccessibilityAction={e => bump(e.nativeEvent.actionName === 'increment' ? 1 : -1)}
    >
      <View style={s.knob} {...pan.panHandlers}>
        <View style={[s.pointerWrap, {transform: [{rotate: `${angle}deg`}]}]}>
          <View style={[s.pointer, accent ? {backgroundColor: accent} : null]} />
        </View>
      </View>
      <Text style={s.caption} numberOfLines={1}>{label}</Text>
      <Text style={s.value}>{display ?? String(value)}</Text>
    </View>
  );
}

const s = StyleSheet.create({
  wrap: {alignItems: 'center', width: 68, gap: 2},
  knob: {
    width: 48, height: 48, borderRadius: 24, backgroundColor: C.knobBody,
    borderWidth: 2, borderColor: C.line, alignItems: 'center', justifyContent: 'center', boxShadow: shadow.knob
  },
  pointerWrap: {width: 48, height: 48, alignItems: 'center'},
  pointer: {width: 3, height: 14, marginTop: 3, borderRadius: 2, backgroundColor: C.v3},
  caption: {userSelect: 'none', minWidth: 88, textAlign: 'center', fontSize: 11, fontWeight: '600', color: C.label, textTransform: 'uppercase', letterSpacing: 0.6},
  value: {userSelect: 'none', fontSize: 11, color: C.help}
});
