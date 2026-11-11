import { rawPrisma } from '../../core/database/prisma.client.js';
import { ListAuditLogsQuery } from './audit.schemas.js';

export interface RecordAuditLogParams {
  companyId: string;
  userId?: string;
  action: string;
  entityType: string;
  entityId: string;
  previousState?: any;
  newState?: any;
  ipAddress?: string;
}

export class AuditService {
  /**
   * Append an immutable record to the audit trail.
   */
  static async recordLog(params: RecordAuditLogParams, tx = rawPrisma) {
    return tx.auditLog.create({
      data: {
        companyId: params.companyId,
        userId: params.userId,
        action: params.action,
        entityType: params.entityType,
        entityId: params.entityId,
        previousState: params.previousState ?? undefined,
        newState: params.newState ?? undefined,
        ipAddress: params.ipAddress,
      },
    });
  }

  /**
   * List audit logs with multi-field filtering and pagination.
   */
  static async listLogs(companyId: string, query: ListAuditLogsQuery) {
    const where = {
      companyId,
      ...(query.action ? { action: query.action } : {}),
      ...(query.entityType ? { entityType: query.entityType } : {}),
      ...(query.entityId ? { entityId: query.entityId } : {}),
      ...(query.userId ? { userId: query.userId } : {}),
    };

    const [logs, total] = await Promise.all([
      rawPrisma.auditLog.findMany({
        where,
        include: {
          user: {
            select: { id: true, fullName: true, email: true },
          },
        },
        orderBy: { timestamp: 'desc' },
        take: query.limit,
        skip: query.offset,
      }),
      rawPrisma.auditLog.count({ where }),
    ]);

    return { total, limit: query.limit, offset: query.offset, logs };
  }
}
