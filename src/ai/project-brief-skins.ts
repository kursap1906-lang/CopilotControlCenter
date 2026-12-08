import type { VisualSkin } from './project-brief-profile.ts';
import type { FontFamily } from './project-brief-theme.ts';
import { palette } from './project-brief-theme.ts';

// Colour tokens of an interface mock-up. "chrome" is the bar/panel colour (app bar, navigation, window title).
export type SkinUi = {
  bg: string; surface: string; surfaceAlt: string; chrome: string; chromeText: string; chromeMuted: string;
  border: string; borderStrong: string; ink: string; text: string; muted: string; faint: string;
  primary: string; primarySoft: string; primaryLine: string; onPrimary: string; link: string; accent: string;
  track: string; knob: string; danger: string; success: string; warning: string; dark: string; white: string;
};

// "notch" cuts only the top-left and bottom-right corner, "chamfer" cuts all four, "leaf" rounds two opposite corners more.
export type SkinShape = 'round' | 'square' | 'chamfer' | 'notch' | 'leaf' | 'pixel';
export type SkinShadow = 'soft' | 'hard' | 'none';
export type SkinBackdrop = 'plain' | 'parchment' | 'vignette' | 'hud' | 'neon' | 'confetti' | 'dither' | 'leaves' | 'leather' | 'luxe';
export type SkinFrame = 'none' | 'ornate' | 'brackets' | 'neon' | 'soft' | 'pixel' | 'vine' | 'rivets' | 'hairline';
export type SkinButton = 'flat' | 'plaque' | 'gothic' | 'chamfer' | 'neon' | 'pill' | 'pixel' | 'leaf' | 'brass' | 'gold';
export type SkinRule = 'line' | 'flourish' | 'tech' | 'neon' | 'dots' | 'dash' | 'vine' | 'diamond' | 'rivets';

export type SkinSpec = {
  dark: boolean;
  ui: SkinUi;
  body: FontFamily;
  display: FontFamily;
  shape: SkinShape;
  shadow: SkinShadow;
  radius: number;
  line: number;
  glow: boolean;
  caps: boolean;
  backdrop: SkinBackdrop;
  frame: SkinFrame;
  button: SkinButton;
  rule: SkinRule;
  seal: boolean;
  // Colours of the device body (phone/tablet bezel, TV bezel) and of the window chrome.
  bezel: string;
  bezelLine: string;
};

const clean: SkinSpec = {
  dark: false,
  ui: {
    bg: '#f3f5f9', surface: palette.white, surfaceAlt: '#f6f8fb', chrome: palette.white, chromeText: palette.ink, chromeMuted: palette.muted,
    border: '#e3e8ef', borderStrong: '#cbd5e1', ink: palette.ink, text: '#334155', muted: palette.muted, faint: '#94a3b8',
    primary: palette.blue, primarySoft: palette.blueSoft, primaryLine: palette.blueLine, onPrimary: palette.white, link: palette.blue, accent: palette.violet,
    track: '#e4e9f1', knob: palette.white, danger: palette.rose, success: palette.green, warning: palette.amber, dark: '#0f172a', white: palette.white,
  },
  body: 'sans', display: 'sans', shape: 'round', shadow: 'soft', radius: 1, line: 1, glow: false, caps: false,
  backdrop: 'plain', frame: 'none', button: 'flat', rule: 'line', seal: false, bezel: '#0f172a', bezelLine: '#475569',
};

export const skinSpecs: Record<VisualSkin, SkinSpec> = {
  clean,
  parchment: {
    dark: false,
    ui: {
      bg: '#ead9ae', surface: '#f6ebcb', surfaceAlt: '#e0c993', chrome: '#5b3a1e', chromeText: '#f8ebc8', chromeMuted: '#d8bd86',
      border: '#b99a62', borderStrong: '#7a5230', ink: '#2b1a0c', text: '#3d2812', muted: '#68502f', faint: '#8a7048',
      primary: '#8a3b1b', primarySoft: '#ecd2a0', primaryLine: '#c9a468', onPrimary: '#fff3d6', link: '#8a3b1b', accent: '#b8862b',
      track: '#d5bd86', knob: '#fbf0d2', danger: '#9b1c1c', success: '#4d7a2a', warning: '#a8650f', dark: '#2b1a0c', white: '#fbf0d2',
    },
    body: 'serif', display: 'serif', shape: 'round', shadow: 'soft', radius: 0.4, line: 1.15, glow: false, caps: false,
    backdrop: 'parchment', frame: 'ornate', button: 'plaque', rule: 'flourish', seal: true, bezel: '#3a2614', bezelLine: '#8a6236',
  },
  dark_fantasy: {
    dark: true,
    ui: {
      bg: '#100b0e', surface: '#1b1418', surfaceAlt: '#27191f', chrome: '#160f14', chromeText: '#f0e6cf', chromeMuted: '#a8966f',
      border: '#4a3a2a', borderStrong: '#9a7b3c', ink: '#f2e8d0', text: '#dccfb4', muted: '#ab9a78', faint: '#7f7157',
      primary: '#9b1f24', primarySoft: '#3b1519', primaryLine: '#8a3a3a', onPrimary: '#fbefd3', link: '#d9b25a', accent: '#c9a24b',
      track: '#2b2025', knob: '#e8dcc2', danger: '#e05a5a', success: '#7fb85f', warning: '#e0aa4a', dark: '#07050a', white: '#f2e8d0',
    },
    body: 'serif', display: 'serif', shape: 'round', shadow: 'none', radius: 0.3, line: 1.1, glow: false, caps: false,
    backdrop: 'vignette', frame: 'ornate', button: 'gothic', rule: 'flourish', seal: true, bezel: '#050305', bezelLine: '#7a6232',
  },
  sci_fi: {
    dark: true,
    ui: {
      bg: '#050b1a', surface: '#0b1730', surfaceAlt: '#11223f', chrome: '#08122a', chromeText: '#e6f6ff', chromeMuted: '#7fb4cf',
      border: '#1b3a63', borderStrong: '#2a8db0', ink: '#e8f7ff', text: '#bfdaec', muted: '#82a8c2', faint: '#5b7d9d',
      primary: '#19c8dc', primarySoft: '#0b3550', primaryLine: '#1b9fba', onPrimary: '#031018', link: '#19c8dc', accent: '#7cf0ff',
      track: '#12274a', knob: '#d8f3ff', danger: '#ff6384', success: '#3ee6a8', warning: '#ffc857', dark: '#020712', white: '#e8f7ff',
    },
    body: 'sans', display: 'sans', shape: 'notch', shadow: 'none', radius: 1, line: 1, glow: true, caps: true,
    backdrop: 'hud', frame: 'brackets', button: 'chamfer', rule: 'tech', seal: false, bezel: '#030814', bezelLine: '#1f8fb0',
  },
  neon: {
    dark: true,
    ui: {
      bg: '#08030f', surface: '#100822', surfaceAlt: '#190d33', chrome: '#0b0518', chromeText: '#ffffff', chromeMuted: '#c7a8f0',
      border: '#5a2380', borderStrong: '#ff3fd8', ink: '#ffffff', text: '#eadfff', muted: '#bda3e6', faint: '#8b6cc0',
      primary: '#ff3fd8', primarySoft: '#3a0f3d', primaryLine: '#b5249a', onPrimary: '#16001c', link: '#ff6fe3', accent: '#22e6ff',
      track: '#241240', knob: '#ffffff', danger: '#ff5273', success: '#3dffa0', warning: '#ffd24a', dark: '#04010a', white: '#ffffff',
    },
    body: 'sans', display: 'mono', shape: 'round', shadow: 'none', radius: 0.5, line: 1.15, glow: true, caps: false,
    backdrop: 'neon', frame: 'neon', button: 'neon', rule: 'neon', seal: false, bezel: '#05010a', bezelLine: '#ff3fd8',
  },
  playful: {
    dark: false,
    ui: {
      bg: '#fff1f8', surface: '#ffffff', surfaceAlt: '#ffe5f3', chrome: '#ffd3ea', chromeText: '#3d1f63', chromeMuted: '#7a53a3',
      border: '#ffc4e1', borderStrong: '#ff8cc6', ink: '#3d1f63', text: '#583a7c', muted: '#7f63a3', faint: '#ad93c9',
      primary: '#dd2f86', primarySoft: '#ffe0f0', primaryLine: '#ff9cce', onPrimary: '#ffffff', link: '#c7227a', accent: '#ffb703',
      track: '#ffd9ec', knob: '#ffffff', danger: '#e11d48', success: '#1fa463', warning: '#e8890c', dark: '#3d1f63', white: '#ffffff',
    },
    body: 'sans', display: 'sans', shape: 'round', shadow: 'soft', radius: 2.2, line: 1.4, glow: false, caps: false,
    backdrop: 'confetti', frame: 'soft', button: 'pill', rule: 'dots', seal: false, bezel: '#6d3fb8', bezelLine: '#a47be6',
  },
  retro: {
    dark: false,
    ui: {
      bg: '#e9e0c4', surface: '#fffbea', surfaceAlt: '#d9cfaa', chrome: '#1c1c34', chromeText: '#fff4cf', chromeMuted: '#c8c0a0',
      border: '#1a1a1a', borderStrong: '#111111', ink: '#111111', text: '#222222', muted: '#4a4a40', faint: '#7a7766',
      primary: '#d62839', primarySoft: '#ffd98a', primaryLine: '#111111', onPrimary: '#ffffff', link: '#c01f30', accent: '#f5b700',
      track: '#cfc5a0', knob: '#fffbea', danger: '#b00020', success: '#1f8a36', warning: '#d9730d', dark: '#16162a', white: '#fffbea',
    },
    body: 'mono', display: 'mono', shape: 'pixel', shadow: 'hard', radius: 1, line: 2, glow: false, caps: true,
    backdrop: 'dither', frame: 'pixel', button: 'pixel', rule: 'dash', seal: false, bezel: '#16162a', bezelLine: '#111111',
  },
  nature: {
    dark: false,
    ui: {
      bg: '#edf3df', surface: '#fbfdf3', surfaceAlt: '#e0ebca', chrome: '#2f6b3f', chromeText: '#f4f8e6', chromeMuted: '#bcd9a8',
      border: '#c5d6a6', borderStrong: '#86a863', ink: '#1d3822', text: '#324a36', muted: '#5a7459', faint: '#86a085',
      primary: '#2b7a3d', primarySoft: '#dcebc6', primaryLine: '#9bc47a', onPrimary: '#ffffff', link: '#2b7a3d', accent: '#8b5e34',
      track: '#d6e4bc', knob: '#ffffff', danger: '#b23f28', success: '#2b7a3d', warning: '#b97c16', dark: '#1d3822', white: '#ffffff',
    },
    body: 'sans', display: 'serif', shape: 'leaf', shadow: 'soft', radius: 1.2, line: 1.1, glow: false, caps: false,
    backdrop: 'leaves', frame: 'vine', button: 'leaf', rule: 'vine', seal: false, bezel: '#2a4630', bezelLine: '#7ea15a',
  },
  corporate: {
    dark: false,
    ui: {
      bg: '#edf0f5', surface: '#ffffff', surfaceAlt: '#f3f5f9', chrome: '#14294d', chromeText: '#ffffff', chromeMuted: '#a9bad6',
      border: '#d3dae6', borderStrong: '#aab5c7', ink: '#0f1f38', text: '#33425a', muted: '#617086', faint: '#93a0b4',
      primary: '#1f3a68', primarySoft: '#e3eaf5', primaryLine: '#9db2d3', onPrimary: '#ffffff', link: '#1f3a68', accent: '#5b7aa8',
      track: '#dde3ed', knob: '#ffffff', danger: '#b3363a', success: '#2e7d5b', warning: '#b7791f', dark: '#0f1f38', white: '#ffffff',
    },
    body: 'sans', display: 'sans', shape: 'round', shadow: 'none', radius: 0.45, line: 1, glow: false, caps: false,
    backdrop: 'plain', frame: 'none', button: 'flat', rule: 'line', seal: false, bezel: '#1b2a44', bezelLine: '#5b6b86',
  },
  luxury: {
    dark: true,
    ui: {
      bg: '#0c0c0e', surface: '#151517', surfaceAlt: '#1e1d1a', chrome: '#0c0c0e', chromeText: '#f3ead2', chromeMuted: '#a69a78',
      border: '#3d3525', borderStrong: '#c8a95b', ink: '#f6edd5', text: '#dacfb2', muted: '#a69a78', faint: '#776c52',
      primary: '#c8a95b', primarySoft: '#2a2416', primaryLine: '#8f7a3e', onPrimary: '#16120a', link: '#d8bc72', accent: '#e8d6a2',
      track: '#2a261e', knob: '#e8d6a2', danger: '#d0605c', success: '#85b36f', warning: '#dba84a', dark: '#050505', white: '#f6edd5',
    },
    body: 'serif', display: 'serif', shape: 'square', shadow: 'none', radius: 0, line: 0.85, glow: false, caps: false,
    backdrop: 'luxe', frame: 'hairline', button: 'gold', rule: 'diamond', seal: false, bezel: '#060607', bezelLine: '#c8a95b',
  },
  steampunk: {
    dark: true,
    ui: {
      bg: '#2c1d13', surface: '#412c1c', surfaceAlt: '#54391f', chrome: '#25170e', chromeText: '#f6e6bd', chromeMuted: '#c5a56e',
      border: '#74502b', borderStrong: '#c9a03c', ink: '#fdeecb', text: '#eddcb5', muted: '#c4a97a', faint: '#957c54',
      primary: '#a8521f', primarySoft: '#5c3a21', primaryLine: '#c47a3f', onPrimary: '#fff4d8', link: '#e3a15a', accent: '#d9ad3e',
      track: '#241610', knob: '#f2e2b8', danger: '#e66a52', success: '#93b653', warning: '#ebb54d', dark: '#190f09', white: '#fdeecb',
    },
    body: 'serif', display: 'serif', shape: 'chamfer', shadow: 'none', radius: 0.5, line: 1.25, glow: false, caps: false,
    backdrop: 'leather', frame: 'rivets', button: 'brass', rule: 'rivets', seal: false, bezel: '#24160c', bezelLine: '#c9a03c',
  },
};
