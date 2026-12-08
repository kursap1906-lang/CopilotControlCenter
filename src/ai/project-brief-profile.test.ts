import assert from 'node:assert/strict';
import test from 'node:test';
import {
  buildVisualProfile, deviceForProfile, devicesForSurvey, inferVisualSkin, visualDeviceLabels, visualDevices, visualProfileSchema,
  visualSkinLabels, visualSkins,
} from './project-brief-profile.ts';
import type { VisualDevice, VisualSkin } from './project-brief-profile.ts';

type Survey = Parameters<typeof devicesForSurvey>[0];

const survey = (extra: Partial<Survey> = {}): Survey => ({
  projectType: 'web_app', applicationType: null, platforms: [], customPlatforms: '', ...extra,
});

test('web and cloud projects are shown in a browser window', () => {
  assert.deepEqual(devicesForSurvey(survey({ platforms: ['web'] })), ['browser']);
  assert.deepEqual(devicesForSurvey(survey({ platforms: ['cloud'] })), ['browser']);
  assert.deepEqual(devicesForSurvey(survey({ platforms: ['web', 'cloud'] })), ['browser'], 'duplicates collapse into one device');
});

test('mobile platforms map to a phone, desktop platforms to a native window, consoles and VR to a TV', () => {
  assert.deepEqual(devicesForSurvey(survey({ projectType: 'mobile_app', platforms: ['ios', 'android'] })), ['phone']);
  assert.deepEqual(devicesForSurvey(survey({ platforms: ['windows', 'macos', 'linux'] })), ['desktop']);
  assert.deepEqual(devicesForSurvey(survey({ platforms: ['console'] })), ['tv']);
  assert.deepEqual(devicesForSurvey(survey({ platforms: ['vr_ar'] })), ['tv']);
});

test('the order of the selected platforms is preserved', () => {
  assert.deepEqual(devicesForSurvey(survey({ platforms: ['web', 'android', 'windows'] })), ['browser', 'phone', 'desktop']);
  assert.deepEqual(devicesForSurvey(survey({ platforms: ['windows', 'android', 'web'] })), ['desktop', 'phone', 'browser']);
});

test('custom platforms are read in Polish and English, with or without diacritics', () => {
  const tabletAndTv = devicesForSurvey(survey({ platforms: ['other'], customPlatforms: 'tablet i telewizor' }));
  assert.ok(tabletAndTv.includes('tablet') && tabletAndTv.includes('tv'), `got ${tabletAndTv.join(', ')}`);
  assert.equal(tabletAndTv.length, 2, 'nothing else is invented');
  assert.deepEqual(devicesForSurvey(survey({ platforms: ['other'], customPlatforms: 'Przeglądarka internetowa i TELEFON' })), ['phone', 'browser']);
  assert.ok(devicesForSurvey(survey({ platforms: ['other'], customPlatforms: 'okulary VR oraz iPad' })).includes('tv'));
  assert.ok(devicesForSurvey(survey({ platforms: ['other'], customPlatforms: 'iPad' })).includes('tablet'));
  assert.ok(devicesForSurvey(survey({ platforms: ['other'], customPlatforms: 'wiersz poleceń / CLI' })).includes('terminal'));
  assert.ok(devicesForSurvey(survey({ platforms: ['other'], customPlatforms: 'Smart TV' })).includes('tv'));
});

test('custom platforms add to the selected ones', () => {
  assert.deepEqual(devicesForSurvey(survey({ platforms: ['web'], customPlatforms: 'tablet' })), ['browser', 'tablet']);
});

test('API and automation projects always get a terminal', () => {
  assert.deepEqual(devicesForSurvey(survey({ projectType: 'api', platforms: ['web'] })), ['browser', 'terminal']);
  assert.deepEqual(devicesForSurvey(survey({ projectType: 'api' })), ['terminal']);
  assert.deepEqual(devicesForSurvey(survey({ projectType: 'automation', platforms: ['linux', 'cloud'] })), ['desktop', 'browser', 'terminal']);
  assert.deepEqual(devicesForSurvey(survey({ projectType: 'api', platforms: ['other'], customPlatforms: 'CLI' })), ['terminal'], 'no duplicates');
});

test('without any platform the project type decides, and the fallback is a desktop window', () => {
  assert.deepEqual(devicesForSurvey(survey({ projectType: 'mobile_app' })), ['phone']);
  assert.deepEqual(devicesForSurvey(survey({ projectType: 'web_app' })), ['browser']);
  assert.deepEqual(devicesForSurvey(survey({ projectType: 'saas' })), ['browser']);
  assert.deepEqual(devicesForSurvey(survey({ projectType: 'e_commerce' })), ['browser']);
  assert.deepEqual(devicesForSurvey(survey({ projectType: 'desktop_app' })), ['desktop']);
  assert.deepEqual(devicesForSurvey(survey({ projectType: 'computer_game' })), ['desktop']);
  assert.deepEqual(devicesForSurvey(survey({ projectType: 'something_new', applicationType: 'mobile' })), ['phone']);
  assert.deepEqual(devicesForSurvey(survey({ projectType: 'something_new', applicationType: 'web' })), ['browser']);
  assert.deepEqual(devicesForSurvey(survey({ projectType: '', applicationType: null })), ['desktop']);
  assert.deepEqual(devicesForSurvey(survey({ projectType: 'something_new', platforms: ['unknown'], customPlatforms: '???' })), ['desktop']);
});

test('the selected platforms win over the project type', () => {
  assert.deepEqual(devicesForSurvey(survey({ projectType: 'mobile_app', platforms: ['web'] })), ['browser']);
});

test('every result is a non-empty list of known, unique devices', () => {
  const platforms = ['web', 'cloud', 'ios', 'android', 'windows', 'macos', 'linux', 'console', 'vr_ar', 'other'];
  for (const projectType of ['api', 'web_app', 'mobile_app', 'computer_game', 'whatever']) {
    for (const platform of [...platforms, '']) {
      const devices = devicesForSurvey(survey({ projectType, platforms: platform ? [platform] : [] }));
      assert.ok(devices.length > 0, `${projectType}/${platform}`);
      assert.equal(new Set(devices).size, devices.length, `${projectType}/${platform}`);
      for (const device of devices) assert.ok((visualDevices as readonly string[]).includes(device), `${projectType}/${platform}: ${device}`);
      assert.ok(visualProfileSchema.safeParse({ skin: 'clean', devices }).success, `${projectType}/${platform}`);
    }
  }
});

const skinCases: Array<[VisualSkin, string]> = [
  ['parchment', 'średniowieczna gra o królestwie i zamkach'],
  ['parchment', 'Strategia w klimacie medieval, rycerze i smoki'],
  ['parchment', 'Gra o Królestwie'],
  ['dark_fantasy', 'Mroczne dark fantasy w stylu soulslike'],
  ['neon', 'gra w klimacie cyberpunk z neonowymi ulicami'],
  ['neon', 'Synthwave i vaporwave'],
  ['sci_fi', 'Kosmiczna przygoda science fiction na statku międzygwiezdnym'],
  ['retro', 'Platformówka w stylu pixel art i 8-bit'],
  ['nature', 'Aplikacja ekologiczna dla rolników i ogrodników'],
  ['playful', 'Kolorowa gra edukacyjna dla dzieci'],
  ['luxury', 'Ekskluzywny butik z biżuterią premium'],
  ['corporate', 'System finansowy dla banku i księgowości'],
  ['steampunk', 'Steampunkowe miasto parowych maszyn'],
  ['clean', 'Aplikacja do zarządzania zadaniami zespołu'],
  ['clean', ''],
];

test('the skin is inferred from the survey texts', () => {
  for (const [expected, text] of skinCases) assert.equal(inferVisualSkin([text]), expected, text);
  assert.equal(inferVisualSkin([]), 'clean');
});

test('inferring the skin looks at every text and prefers the strongest match', () => {
  assert.equal(inferVisualSkin(['Gra przeglądarkowa', 'o średniowiecznych zamkach i rycerzach']), 'parchment');
  assert.equal(inferVisualSkin(['neon', 'neon', 'neon', 'zamek']), 'neon');
  assert.equal(inferVisualSkin(['dark fantasy']), 'dark_fantasy', 'a tie goes to the more specific skin');
});

test('everyday Polish words do not trigger a themed skin', () => {
  assert.equal(inferVisualSkin(['Zamknij zgłoszenie i zamknij zamówienie po zakończeniu']), 'clean');
  assert.equal(inferVisualSkin(['Zarządzanie zamówieniami i fakturami']), 'clean');
});

test('every skin and device has a label for the AI prompts', () => {
  for (const skin of visualSkins) assert.ok(visualSkinLabels[skin].trim().length > 5, skin);
  for (const device of visualDevices) assert.ok(visualDeviceLabels[device].trim().length > 3, device);
  assert.equal(new Set(visualSkins).size, visualSkins.length);
});

test('a requested device that the project does not use is replaced by the closest allowed one', () => {
  assert.equal(deviceForProfile('phone', ['browser']), 'browser');
  assert.equal(deviceForProfile('tablet', ['desktop', 'browser']), 'browser');
  assert.equal(deviceForProfile('desktop', ['browser']), 'browser');
  assert.equal(deviceForProfile('browser', ['phone']), 'phone');
  assert.equal(deviceForProfile('tv', ['phone']), 'phone');
  assert.equal(deviceForProfile('terminal', ['browser', 'phone']), 'browser');
});

test('an allowed device is kept as requested', () => {
  for (const device of visualDevices) assert.equal(deviceForProfile(device, visualDevices), device);
  assert.equal(deviceForProfile('phone', ['browser', 'phone']), 'phone');
});

test('unknown requests fall back to the first allowed device, then to a desktop window', () => {
  assert.equal(deviceForProfile('hologram', ['tv', 'phone']), 'tv');
  assert.equal(deviceForProfile('', ['phone']), 'phone');
  assert.equal(deviceForProfile('phone', []), 'desktop');
  assert.equal(deviceForProfile('hologram', []), 'desktop');
});

test('the visual profile combines the inferred or explicit skin with the devices of the survey', () => {
  const inferred = buildVisualProfile({ ...survey({ platforms: ['web'] }), texts: ['średniowieczna gra o królestwie i zamkach'] });
  assert.deepEqual(inferred, { skin: 'parchment', devices: ['browser'] });
  const explicit = buildVisualProfile({ ...survey({ platforms: ['ios', 'android'] }), skin: 'neon', texts: ['średniowieczna gra'] });
  assert.deepEqual(explicit, { skin: 'neon', devices: ['phone'] });
  const nullSkin = buildVisualProfile({ ...survey({ platforms: ['console'] }), skin: null, texts: ['cyberpunk'] });
  assert.deepEqual(nullSkin, { skin: 'neon', devices: ['tv'] });
});

test('the profile schema accepts known skins and devices only, without duplicates', () => {
  assert.ok(visualProfileSchema.safeParse({ skin: 'parchment', devices: ['browser', 'phone'] }).success);
  assert.ok(!visualProfileSchema.safeParse({ skin: 'gothic', devices: ['browser'] }).success, 'unknown skin');
  assert.ok(!visualProfileSchema.safeParse({ skin: 'clean', devices: [] }).success, 'at least one device');
  assert.ok(!visualProfileSchema.safeParse({ skin: 'clean', devices: ['browser', 'browser'] }).success, 'duplicate device');
  assert.ok(!visualProfileSchema.safeParse({ skin: 'clean', devices: ['hologram'] }).success, 'unknown device');
  assert.ok(!visualProfileSchema.safeParse({ skin: 'clean', devices: ['phone'], extra: true }).success, 'strict object');
  for (const skin of visualSkins) assert.ok(visualProfileSchema.safeParse({ skin, devices: [...visualDevices] as VisualDevice[] }).success, skin);
});
