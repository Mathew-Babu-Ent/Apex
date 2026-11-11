import { rawPrisma } from '../../core/database/prisma.client.js';
import { BadRequestError, NotFoundError } from '../../core/errors/app.error.js';
import {
  buildCanonicalReleasePayload,
  compareSemver,
  signReleaseManifest,
} from '../../core/security/security.middleware.js';
import { CreateReleaseInput } from './releases.schemas.js';

export class ReleasesService {
  /**
   * Retrieve the latest active release + any active critical lock deadline for a desktop client.
   * Returns serverTimeUtc so clients do not trust tamperable local OS clocks alone.
   */
  static async getLatestManifest(platform = 'windows', currentVersion?: string) {
    const normalizedPlatform = platform.toLowerCase();

    const [latest, activeCritical] = await Promise.all([
      rawPrisma.appRelease.findFirst({
        where: { platform: normalizedPlatform, isActive: true },
        orderBy: { publishedAt: 'desc' },
      }),
      rawPrisma.appRelease.findFirst({
        where: { platform: normalizedPlatform, isActive: true, severity: 'CRITICAL' },
        orderBy: { publishedAt: 'desc' },
      }),
    ]);

    const serverTime = new Date();

    if (!latest) {
      return {
        platform: normalizedPlatform,
        serverTimeUtc: serverTime.toISOString(),
        updateAvailable: false,
        mustUpdateNow: false,
        release: null,
        criticalDeadlineUtc: null,
      };
    }

    const updateAvailable = currentVersion
      ? compareSemver(currentVersion, latest.version) < 0
      : false;

    const effectiveCritical = activeCritical ?? (latest.severity === 'CRITICAL' ? latest : null);
    const lockAfterUtc = effectiveCritical?.lockAfterUtc ?? null;
    const isBelowMinRequired = currentVersion && effectiveCritical
      ? compareSemver(currentVersion, effectiveCritical.minRequiredVersion) < 0
      : false;

    const mustUpdateNow = Boolean(
      isBelowMinRequired && lockAfterUtc && serverTime.getTime() >= lockAfterUtc.getTime()
    );

    return {
      platform: normalizedPlatform,
      serverTimeUtc: serverTime.toISOString(),
      updateAvailable,
      mustUpdateNow,
      criticalDeadlineUtc: lockAfterUtc ? lockAfterUtc.toISOString() : null,
      release: {
        id: latest.id,
        platform: latest.platform,
        version: latest.version,
        minRequiredVersion: latest.minRequiredVersion,
        severity: latest.severity,
        graceHours: latest.graceHours,
        lockAfterUtc: latest.lockAfterUtc ? latest.lockAfterUtc.toISOString() : null,
        downloadUrl: latest.downloadUrl,
        sha256: latest.sha256,
        signature: latest.signature,
        releaseNotes: latest.releaseNotes,
        publishedAt: latest.publishedAt.toISOString(),
      },
      criticalPolicy: effectiveCritical
        ? {
            version: effectiveCritical.version,
            minRequiredVersion: effectiveCritical.minRequiredVersion,
            severity: effectiveCritical.severity,
            lockAfterUtc: effectiveCritical.lockAfterUtc
              ? effectiveCritical.lockAfterUtc.toISOString()
              : null,
            downloadUrl: effectiveCritical.downloadUrl,
            sha256: effectiveCritical.sha256,
            signature: effectiveCritical.signature,
          }
        : null,
    };
  }

  /**
   * Publish a new signed release (called by CI/CD or Platform Admin).
   */
  static async publishRelease(input: CreateReleaseInput, publishedById?: string) {
    const minRequiredVersion = input.minRequiredVersion || input.version;
    const now = new Date();
    const lockAfterUtc =
      input.severity === 'CRITICAL'
        ? input.lockAfterUtc
          ? new Date(input.lockAfterUtc)
          : new Date(now.getTime() + input.graceHours * 60 * 60 * 1000)
        : null;

    const canonicalInput = {
      platform: input.platform,
      version: input.version,
      minRequiredVersion,
      severity: input.severity,
      lockAfterUtc: lockAfterUtc ? lockAfterUtc.toISOString() : null,
      downloadUrl: input.downloadUrl,
      sha256: input.sha256.toLowerCase(),
    };

    let signature = input.signature;
    if (!signature) {
      const privateKeyPem = process.env.APEX_RELEASE_PRIVATE_KEY?.replace(/\\n/g, '\n')?.trim();
      if (!privateKeyPem) {
        throw new BadRequestError(
          'A pre-signed manifest signature or server APEX_RELEASE_PRIVATE_KEY is required to publish a verifiable release.'
        );
      }
      signature = signReleaseManifest(canonicalInput, privateKeyPem);
    }

    const release = await rawPrisma.appRelease.upsert({
      where: {
        platform_version: {
          platform: input.platform,
          version: input.version,
        },
      },
      update: {
        minRequiredVersion,
        severity: input.severity,
        graceHours: input.graceHours,
        lockAfterUtc,
        downloadUrl: input.downloadUrl,
        sha256: input.sha256.toLowerCase(),
        signature,
        releaseNotes: input.releaseNotes,
        isActive: true,
        publishedAt: now,
        publishedById: publishedById || null,
      },
      create: {
        platform: input.platform,
        version: input.version,
        minRequiredVersion,
        severity: input.severity,
        graceHours: input.graceHours,
        lockAfterUtc,
        downloadUrl: input.downloadUrl,
        sha256: input.sha256.toLowerCase(),
        signature,
        releaseNotes: input.releaseNotes,
        isActive: true,
        publishedAt: now,
        publishedById: publishedById || null,
      },
    });

    return {
      release,
      canonicalPayload: buildCanonicalReleasePayload(canonicalInput),
    };
  }

  static async listReleases(platform?: string) {
    return rawPrisma.appRelease.findMany({
      where: platform ? { platform: platform.toLowerCase() } : undefined,
      orderBy: { publishedAt: 'desc' },
      take: 50,
    });
  }

  static async setReleaseActiveStatus(releaseId: string, isActive: boolean) {
    const existing = await rawPrisma.appRelease.findUnique({ where: { id: releaseId } });
    if (!existing) {
      throw new NotFoundError('AppRelease', releaseId);
    }

    return rawPrisma.appRelease.update({
      where: { id: releaseId },
      data: { isActive },
    });
  }
}
