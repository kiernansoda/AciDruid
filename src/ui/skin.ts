// Ligne-claire surface helpers: no blur or gradients, just flat fills with hard offset
// "ink" shadows. Outlines come from borders on each element.
const INK = '#141414';
const NONE = '0px 0px 0px 0px rgba(0,0,0,0)';

export const shadow = {
  raised: `0px 3px 0px ${INK}`,
  raisedDark: `0px 3px 0px ${INK}`,
  recessed: NONE,
  pressed: NONE,
  knob: `0px 3px 0px ${INK}`,
  sheet: `0px -4px 0px ${INK}`,
  lit: (_color: string) => `0px 3px 0px ${INK}`,
  led: (_color: string) => NONE
};

// Hard offset lettering shadow for the title.
export const engraved = {
  textShadowColor: '#2e9e3f',
  textShadowOffset: {width: 2, height: 2},
  textShadowRadius: 0
} as const;
