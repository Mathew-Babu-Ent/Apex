import { rawPrisma } from '../../core/database/prisma.client.js';
import { BadRequestError, NotFoundError } from '../../core/errors/app.error.js';

export const CURRENT_TERMS_VERSION = '1.0.0';

export class LegalService {
  /**
   * Get current Terms of Service content and metadata.
   */
  static getTerms() {
    return {
      version: CURRENT_TERMS_VERSION,
      title: 'Apex Terms of Service & Commercial SaaS Agreement',
      effectiveDate: '2026-11-25',
      jurisdiction: 'Kingdom of Bahrain',
      applicableLaws: [
        'Bahrain Legislative Decree No. 54 of 2018 (Electronic Communications and Transactions)',
        'Bahrain Law No. 30 of 2018 (Personal Data Protection Law)',
        'Bahrain Decree-Law No. 48 of 2018 (Value Added Tax Law)',
      ],
      summary:
        'By using Apex, you confirm that you are an authorized representative of your business entity and agree to all terms of multi-tenant SaaS operation, data processing as defined by Bahrain PDPL, and statutory 10-year financial record retention under Bahrain NBR standards.',
    };
  }

  /**
   * Retrieve acceptance status for an authenticated user.
   */
  static async getStatus(userId: string) {
    const user = await rawPrisma.user.findUnique({
      where: { id: userId },
      select: {
        id: true,
        email: true,
        tosAcceptedVersion: true,
        tosAcceptedAt: true,
        tosAcceptedIp: true,
      },
    });

    if (!user) {
      throw new NotFoundError('User account not found');
    }

    const isAccepted = user.tosAcceptedVersion === CURRENT_TERMS_VERSION;

    return {
      isAccepted,
      currentVersion: CURRENT_TERMS_VERSION,
      acceptedVersion: user.tosAcceptedVersion,
      acceptedAt: user.tosAcceptedAt,
    };
  }

  /**
   * Record clickwrap acceptance of Terms of Service.
   */
  static async acceptTerms(input: {
    userId: string;
    version: string;
    ipAddress?: string;
    userAgent?: string;
  }) {
    if (input.version !== CURRENT_TERMS_VERSION) {
      throw new BadRequestError(
        `Invalid terms version. Current active version is ${CURRENT_TERMS_VERSION}`
      );
    }

    const now = new Date();

    return rawPrisma.$transaction(async (tx) => {
      // 1. Update user master record
      const updatedUser = await tx.user.update({
        where: { id: input.userId },
        data: {
          tosAcceptedVersion: input.version,
          tosAcceptedAt: now,
          tosAcceptedIp: input.ipAddress || null,
        },
      });

      // 2. Append to immutable clickwrap audit log
      const log = await tx.termsAcceptanceLog.create({
        data: {
          userId: input.userId,
          version: input.version,
          document: 'TERMS_OF_SERVICE',
          ipAddress: input.ipAddress || null,
          userAgent: input.userAgent || null,
          acceptedAt: now,
        },
      });

      return {
        success: true,
        version: input.version,
        acceptedAt: now,
        logId: log.id,
      };
    });
  }
}
