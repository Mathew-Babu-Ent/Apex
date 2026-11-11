import { Queue, Worker, Job } from 'bullmq';
import { Redis } from 'ioredis';
import { OutboxService } from './outbox.service.js';
import { OutboxDispatcher } from './outbox.dispatcher.js';

export class OutboxWorker {
  private static queue: Queue | null = null;
  private static worker: Worker | null = null;
  private static redisConnection: Redis | null = null;

  /**
   * Process a batch of pending events directly from DB.
   * Useful for immediate test executions, scheduled cron sweeps, or when Redis is unavailable.
   */
  static async processPendingEventsBatch(limit = 20): Promise<{ processed: number; failed: number }> {
    const events = await OutboxService.fetchPendingEvents(limit);
    let processed = 0;
    let failed = 0;

    for (const event of events) {
      try {
        await OutboxDispatcher.dispatch(event.eventType, event.payload, event.companyId);
        await OutboxService.markCompleted(event.id);
        processed++;
      } catch (err: any) {
        await OutboxService.markFailed(event.id, err?.message || 'Unknown processing error');
        failed++;
      }
    }

    return { processed, failed };
  }

  /**
   * Start BullMQ background worker connected to Redis.
   */
  static async startWorker() {
    if (this.worker) return;

    const redisUrl = process.env.REDIS_URL || 'redis://localhost:6379';
    this.redisConnection = new Redis(redisUrl, { maxRetriesPerRequest: null });

    this.queue = new Queue('apex-outbox', {
      connection: this.redisConnection,
    });

    this.worker = new Worker(
      'apex-outbox',
      async (job: Job) => {
        const { eventId, eventType, payload, companyId } = job.data;
        await OutboxDispatcher.dispatch(eventType, payload, companyId);
        await OutboxService.markCompleted(eventId);
      },
      {
        connection: this.redisConnection,
        concurrency: 5,
      }
    );

    this.worker.on('failed', async (job: Job | undefined, err: Error) => {
      if (job?.data?.eventId) {
        await OutboxService.markFailed(job.data.eventId, err.message);
      }
    });
  }

  /**
   * Graceful shutdown of BullMQ worker and Redis connection.
   */
  static async stopWorker() {
    if (this.worker) {
      await this.worker.close();
      this.worker = null;
    }
    if (this.queue) {
      await this.queue.close();
      this.queue = null;
    }
    if (this.redisConnection) {
      await this.redisConnection.quit();
      this.redisConnection = null;
    }
  }
}
