import { z } from 'zod';

// Look of the generated UI references (mockups) and the device frames they are drawn in.
export const visualSkins = [
  'clean', 'parchment', 'dark_fantasy', 'sci_fi', 'neon', 'playful', 'retro', 'nature', 'corporate', 'luxury', 'steampunk',
] as const;
export const visualDevices = ['phone', 'tablet', 'desktop', 'browser', 'terminal', 'tv'] as const;

export type VisualSkin = (typeof visualSkins)[number];
export type VisualDevice = (typeof visualDevices)[number];

export const visualProfileSchema = z.object({
  skin: z.enum(visualSkins),
  devices: z.array(z.enum(visualDevices)).min(1).max(visualDevices.length),
}).strict().refine((profile) => new Set(profile.devices).size === profile.devices.length, {
  message: 'Urządzenia nie mogą się powtarzać.',
});

export type VisualProfile = z.infer<typeof visualProfileSchema>;

export const visualSkinLabels: Record<VisualSkin, string> = {
  clean: 'nowoczesny, czysty interfejs',
  parchment: 'średniowieczny pergamin (ciepłe, ziemiste kolory, pismo szeryfowe)',
  dark_fantasy: 'mroczne fantasy (ciemne tło, złote i krwiste akcenty)',
  sci_fi: 'science fiction (chłodne błękity, hologramy)',
  neon: 'cyberpunk / neon (ciemne tło, jaskrawe neony)',
  playful: 'kolorowy, zabawowy (zaokrąglone kształty, jasne kolory)',
  retro: 'retro / pixel-art (kanciaste ramki, ograniczona paleta)',
  nature: 'naturalny, ekologiczny (zielenie i brązy)',
  corporate: 'korporacyjny / finansowy (stonowany granat i szarość)',
  luxury: 'luksusowy / premium (czerń, złoto, pismo szeryfowe)',
  steampunk: 'steampunk (mosiądz, miedź, ciepłe brązy)',
};

export const visualDeviceLabels: Record<VisualDevice, string> = {
  phone: 'telefon',
  tablet: 'tablet',
  desktop: 'aplikacja desktopowa (okno systemowe)',
  browser: 'przeglądarka internetowa (okno z paskiem adresu)',
  terminal: 'terminal / wiersz poleceń',
  tv: 'ekran TV, konsola lub gogle VR/AR (szeroki ekran z HUD)',
};

const normalize = (text: string): string => text.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/ł/g, 'l');

type SurveyPlatformInput = {
  projectType: string;
  applicationType: string | null;
  platforms: readonly string[];
  customPlatforms: string;
};

// The devices an interface of this project is used on; mockups must not leave this set.
export function devicesForSurvey(input: SurveyPlatformInput): VisualDevice[] {
  const found = new Set<VisualDevice>();
  for (const platform of input.platforms) {
    if (platform === 'web' || platform === 'cloud') found.add('browser');
    else if (platform === 'ios' || platform === 'android') found.add('phone');
    else if (platform === 'windows' || platform === 'macos' || platform === 'linux') found.add('desktop');
    else if (platform === 'console' || platform === 'vr_ar') found.add('tv');
  }
  const custom = normalize(input.customPlatforms);
  if (/tablet|ipad/.test(custom)) found.add('tablet');
  if (/telefon|phone|mobil|smartfon|iphone/.test(custom)) found.add('phone');
  if (/przegladark|browser|\bweb\b|www|strona/.test(custom)) found.add('browser');
  if (/smart ?tv|telewiz|\btv\b|konsol|\bvr\b|\bar\b|okulary|gogle/.test(custom)) found.add('tv');
  if (/\bcli\b|terminal|linia polecen|wiersz polecen/.test(custom)) found.add('terminal');
  if (/desktop|pulpit|windows|macos|linux/.test(custom)) found.add('desktop');
  if (found.size === 0) {
    const byType: Partial<Record<string, VisualDevice>> = {
      mobile_app: 'phone', web_app: 'browser', website: 'browser', saas: 'browser', e_commerce: 'browser',
      desktop_app: 'desktop', computer_game: 'desktop', api: 'terminal', automation: 'terminal',
    };
    const byApplication: Partial<Record<string, VisualDevice>> = { mobile: 'phone', desktop: 'desktop', web: 'browser' };
    found.add(byType[input.projectType] ?? (input.applicationType ? byApplication[input.applicationType] : undefined) ?? 'desktop');
  }
  if (input.projectType === 'api' || input.projectType === 'automation') found.add('terminal');
  return [...found];
}

const skinKeywords: ReadonlyArray<readonly [VisualSkin, RegExp]> = [
  ['steampunk', /steampunk|parow[aey]\b|wiktorian/g],
  ['dark_fantasy', /dark fantasy|mroczn|gotyck|gothic|nekromant|wampir|demon|soulslike|grimdark/g],
  ['parchment', /sredniowiecz|medieval|rycerz|knight|krolestw|kingdom|feudal|zamek|zamk(?!n)|castle|pergamin|kronik|chlop|wiking|viking|fantasy|elf\b|elfy|krasnolud|smok|dragon/g],
  ['neon', /cyberpunk|neon|synthwave|vaporwave|cyber/g],
  ['sci_fi', /sci-?fi|science fiction|kosmi|galakty|futurys|hologra|orbit|statek|planet/g],
  ['retro', /retro|pixel|8-?bit|16-?bit|arcade|old-?school|vintage/g],
  ['nature', /natur|ekolog|\beko\b|rolnic|farm|ogrod|zielon|zwierz|las\b|lasy/g],
  ['playful', /dzieci|bajk|kolorow|zabaw|kreskowk|cartoon|familijn|przedszkol|maskotk/g],
  ['luxury', /luksus|luxury|premium|elegan|bizuter|high-?end|hotel|ekskluzyw/g],
  ['corporate', /korporac|enterprise|\bb2b\b|bank|finans|ksiegow|\berp\b|\bcrm\b|ubezpiecz|logistyk/g],
];

// Fallback used when the AI triage does not name a skin: the best keyword match in the survey texts.
export function inferVisualSkin(texts: readonly string[]): VisualSkin {
  const haystack = normalize(texts.join(' \n '));
  let best: VisualSkin = 'clean';
  let bestScore = 0;
  for (const [skin, pattern] of skinKeywords) {
    const score = haystack.match(pattern)?.length ?? 0;
    if (score > bestScore) {
      best = skin;
      bestScore = score;
    }
  }
  return best;
}

const deviceAffinity: Record<VisualDevice, readonly VisualDevice[]> = {
  phone: ['tablet', 'browser', 'desktop', 'tv', 'terminal'],
  tablet: ['phone', 'browser', 'desktop', 'tv', 'terminal'],
  desktop: ['browser', 'tablet', 'tv', 'phone', 'terminal'],
  browser: ['desktop', 'tablet', 'tv', 'phone', 'terminal'],
  terminal: ['desktop', 'browser', 'tv', 'tablet', 'phone'],
  tv: ['desktop', 'browser', 'tablet', 'phone', 'terminal'],
};

// Maps a requested frame to one the project really uses (a browser game never gets a phone frame).
export function deviceForProfile(requested: string, allowed: readonly VisualDevice[]): VisualDevice {
  if ((allowed as readonly string[]).includes(requested)) return requested as VisualDevice;
  const preferences = (deviceAffinity as Record<string, readonly VisualDevice[]>)[requested] ?? [];
  return preferences.find((device) => allowed.includes(device)) ?? allowed[0] ?? 'desktop';
}

export function buildVisualProfile(input: SurveyPlatformInput & { skin?: VisualSkin | null; texts: readonly string[] }): VisualProfile {
  return {
    skin: input.skin ?? inferVisualSkin(input.texts),
    devices: devicesForSurvey(input),
  };
}
