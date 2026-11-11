export type OutboxEventHandler = (payload: any, companyId: string) => Promise<void>;

export class OutboxDispatcher {
  private static handlers = new Map<string, OutboxEventHandler>();

  static {
    // 1. POS Receipt Generated Handler
    this.register('POS_RECEIPT_GENERATED', async (payload, companyId) => {
      // Formats digital receipt, logs simulated digital dispatch / thermal print job
      // In production, dispatches to thermal printer network or WhatsApp Business API
    });

    // 2. Invoice Generated Handler
    this.register('INVOICE_GENERATED', async (payload, companyId) => {
      // In production, signs PDF with NBR digital stamp and sends to customer
    });

    // 3. Stock Alert Triggered Handler
    this.register('STOCK_ALERT_TRIGGERED', async (payload, companyId) => {
      // In production, sends low-stock push notification to manager mobile app
    });
  }

  static register(eventType: string, handler: OutboxEventHandler) {
    this.handlers.set(eventType, handler);
  }

  static async dispatch(eventType: string, payload: any, companyId: string): Promise<void> {
    const handler = this.handlers.get(eventType);
    if (handler) {
      await handler(payload, companyId);
    }
  }

  static getRegisteredTypes(): string[] {
    return Array.from(this.handlers.keys());
  }
}
