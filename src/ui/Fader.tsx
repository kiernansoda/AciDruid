import {useMemo, useRef} from 'react';
import {PanResponder, StyleSheet, Text, View} from 'react-native';
import {shadow} from './skin';
import {C} from './theme';

type Props = {
  label: string;
  value: number; // 0-100
  onChange: (v: number) => void;
  defaultValue?: number;
  accent?: string; // fill colour
  height?: number;
  dim?: boolean; // e.g. muted
};

const clamp = (v: number) => Math.min(100, Math.max(0, v));

// Vertical level fader. Drag up/down; double-tap resets. Screen readers: swipe up/down.
export function Fader({label, value, onChange, defaultValue = 75, accent = C.led, height = 190, dim}: Props) {
  const live = useRef({value, onChange, defaultValue, height});
  live.current = {value, onChange, defaultValue, height};
  const start = useRef(value);
  const moved = useRef(false);
  const lastTap = useRef(0);

  const emit = (raw: number) => {
    const next = Math.round(clamp(raw));
    if (next !== live.current.value) live.current.onChange(next);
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
          if (Math.abs(g.dy) > 3) moved.current = true;
          emit(start.current + (-g.dy / (live.current.height - 24)) * 100);
        },
        onPanResponderRelease: () => {
          if (moved.current) return;
          const now = Date.now();
          if (now - lastTap.current < 400) emit(live.current.defaultValue);
          lastTap.current = now;
        }
      }),
    // eslint-disable-next-line react-hooks/exhaustive-deps
    []
  );

  const travel = height - 24;
  const y = travel - (value / 100) * travel; // cap position from top of the track
  return (
    <View
      style={s.wrap}
      accessible
      accessibilityRole="adjustable"
      accessibilityLabel={`${label} level`}
      accessibilityValue={{min: 0, max: 100, now: value}}
      accessibilityActions={[{name: 'increment'}, {name: 'decrement'}]}
      onAccessibilityAction={e => emit(value + (e.nativeEvent.actionName === 'increment' ? 5 : -5))}
    >
      <View style={[s.track, {height}, dim && s.dim]} {...pan.panHandlers}>
        <View style={s.slot} />
        <View style={[s.fill, {height: height - y - 12, backgroundColor: accent}]} />
        <View style={[s.cap, {top: y}]} />
      </View>
      <Text style={s.value}>{value}</Text>
    </View>
  );
}

const s = StyleSheet.create({
  wrap: {alignItems: 'center', gap: 2},
  track: {width: 40, alignItems: 'center', justifyContent: 'flex-end'},
  dim: {opacity: 0.4},
  slot: {position: 'absolute', top: 6, bottom: 6, width: 6, borderRadius: 3, backgroundColor: C.knobTrack, },
  fill: {position: 'absolute', bottom: 6, width: 6, borderRadius: 3},
  cap: {position: 'absolute', width: 34, height: 24, borderRadius: 5, backgroundColor: C.knobBody, borderWidth: 2, borderColor: C.line, boxShadow: shadow.knob},
  value: {fontSize: 10, color: C.help, userSelect: 'none'}
});
