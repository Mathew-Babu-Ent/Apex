import { rawPrisma } from '../database/prisma.client.js';

export interface CreateOutboxEventParams {
  companyId: string;
  eventType: string;
  payload: Record<string, any>;
}

export class OutboxService {
  /**
   * Enqueue an event into the transactional outbox table.
   * Can be passed an existing Prisma transaction client for atomicity.
   */
  static async enqueueEvent(params: CreateOutboxEventParams, tx = rawPrisma) {
    return tx.outboxEvent.create({
      data: {
        companyId: params.companyId,
        eventType: params.eventType,
        payload: params.payload,
        status: 'PENDING',
        retryCount: 0,
      },
    });
  }

  /**
   * Fetch pending outbox events for background processing.
   */
  static async fetchPendingEvents(limit = 20) {
    return rawPrisma.outboxEvent.findMany({
      where: {
        status: 'PENDING',
        retryCount: { lt: 5 }, // Max 5 retries
      },
      orderBy: { createdAt: 'asc' },
      take: limit,
    });
  }

  /**
   * Mark an outbox event as COMPLETED.
   */
  static async markCompleted(eventId: string) {
    return rawPrisma.outboxEvent.updateMany({
      where: { id: eventId },
      data: {
        status: 'COMPLETED',
      },
    });
  }

  /**
   * Mark an outbox event as FAILED with error message and retry count increment.
   */
  static async markFailed(eventId: string, errorMessage: string) {
    return rawPrisma.outboxEvent.updateMany({
      where: { id: eventId },
      data: {
        status: 'FAILED',
        errorMessage,
        retryCount: { increment: 1 },
      },
    });
  }

  /**
   * List outbox events for a company (with status filtering).
   */
  static async listEvents(companyId: string, status?: string, limit = 50) {
    return rawPrisma.outboxEvent.findMany({
      where: {
        companyId,
        ...(status ? { status } : {}),
      },
      orderBy: { createdAt: 'desc' },
      take: limit,
    });
  }
}
