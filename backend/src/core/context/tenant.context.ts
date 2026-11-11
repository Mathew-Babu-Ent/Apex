import { AsyncLocalStorage } from 'node:async_hooks';

export interface TenantContext {
  companyId: string;
  userId: string;
  email: string;
  roles: string[];
  permissions: string[];
}

const asyncLocalStorage = new AsyncLocalStorage<TenantContext>();

export class TenantContextHolder {
  /**
   * Run a function with the specified tenant context.
   */
  static run<T>(context: TenantContext, fn: () => T): T {
    return asyncLocalStorage.run(context, fn);
  }

  /**
   * Get the current request's tenant context.
   * Throws if called outside an authenticated tenant context.
   */
  static getRequired(): TenantContext {
    const ctx = asyncLocalStorage.getStore();
    if (!ctx || !ctx.companyId) {
      throw new Error('TenantContext error: No active company context found on the execution stack.');
    }
    return ctx;
  }

  /**
   * Get current context if available, or null.
   */
  static get(): TenantContext | undefined {
    return asyncLocalStorage.getStore();
  }

  /**
   * Convenience getter for current company ID.
   */
  static getCompanyId(): string {
    return this.getRequired().companyId;
  }

  /**
   * Convenience getter for current user ID.
   */
  static getUserId(): string {
    return this.getRequired().userId;
  }
}
