import type { PrismaClient } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';
import type { LocalFileScanner } from './local-file-scanner.ts';
import { requireCleanCommunityScan, type ScanResult, type ScanTarget, type VirusTotalScanner } from '../workspace/community-link-scanner.ts';

export class Antivirus {
  constructor(
    privateStore: PrismaClient,
    localScanner: LocalFileScanner,
    urlScanner: VirusTotalScanner,
  ) {
    this.store = privateStore;
    this.local = localScanner;
    this.urls = urlScanner;
  }

  private readonly store: PrismaClient;
  private readonly local: LocalFileScanner;
  private readonly urls: VirusTotalScanner;

  async enabled(): Promise<boolean> {
    const settings = await this.store.antivirusSettings.findUnique({ where: { id: 'global' } });
    if (!settings) throw new ApiError(503, 'ANTIVIRUS_SETTINGS_UNAVAILABLE', 'Ustawienia antywirusa nie są zainicjalizowane.');
    return settings.enabled;
  }

  async scanFile(content: Uint8Array): Promise<void> {
    if (await this.enabled()) await this.local.scan(content);
  }

  async scanTargets(targets: ScanTarget[]): Promise<{ status: 'CLEAN' | 'UNVERIFIED'; results: ScanResult[] }> {
    if (!await this.enabled()) return { status: 'UNVERIFIED', results: [] };
    const files = targets.filter((target): target is Extract<ScanTarget, { kind: 'file' }> => target.kind === 'file');
    const urls = targets.filter((target): target is Extract<ScanTarget, { kind: 'url' }> => target.kind === 'url');
    const results: ScanResult[] = [];
    for (const file of files) {
      await this.local.scan(file.content);
      results.push({ kind: 'file', target: file.target, source: file.source, verdict: 'CLEAN', malicious: 0, suspicious: 0, harmless: 1 });
    }
    results.push(...await this.urls.scanAll(urls));
    requireCleanCommunityScan(results);
    return { status: 'CLEAN', results };
  }

  get urlsConfigured(): boolean {
    return this.urls.configured;
  }
}
