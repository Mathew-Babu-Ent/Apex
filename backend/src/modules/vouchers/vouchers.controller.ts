import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { clampPagination } from '../../core/security/security.middleware.js';
import { authenticate, requireAnyPermission, requirePermissions } from '../rbac/rbac.guard.js';
import { VouchersService } from './vouchers.service.js';
import {
  createPaymentVoucherSchema,
  createReceiptVoucherSchema,
  listVouchersQuerySchema,
  voidVoucherSchema,
} from './vouchers.schemas.js';

export const vouchersRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  // 1. List Receipt & Payment Vouchers
  app.get(
    '/vouchers',
    {
      preHandler: [authenticate, requireAnyPermission('invoicing.view', 'purchases.view', 'acc.view_coa')],
      schema: {
        description: 'List standardized Receipt Vouchers (RV-*) and Payment Vouchers (PV-*)',
        tags: ['Accounting & Vouchers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const query = listVouchersQuerySchema.parse(request.query || {});
      const bounded = clampPagination(query.limit, query.offset);
      const result = await VouchersService.listVouchers(companyId, {
        customerId: query.customerId,
        supplierId: query.supplierId,
        invoiceId: query.invoiceId,
        billId: query.billId,
        status: query.status,
        limit: bounded.limit,
        offset: bounded.offset,
      });
      return reply.send(result);
    }
  );

  // 2. Get Single Receipt Voucher
  app.get(
    '/vouchers/receipt/:id',
    {
      preHandler: [authenticate, requireAnyPermission('invoicing.view', 'acc.view_coa')],
      schema: {
        description: 'Fetch a single Receipt Voucher by ID',
        tags: ['Accounting & Vouchers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const { id } = request.params as { id: string };
      const receiptVoucher = await VouchersService.getReceiptVoucherById(companyId, id);
      return reply.send({ receiptVoucher });
    }
  );

  // 3. Get Single Payment Voucher
  app.get(
    '/vouchers/payment/:id',
    {
      preHandler: [authenticate, requireAnyPermission('purchases.view', 'acc.view_coa')],
      schema: {
        description: 'Fetch a single Payment Voucher by ID',
        tags: ['Accounting & Vouchers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const { id } = request.params as { id: string };
      const paymentVoucher = await VouchersService.getPaymentVoucherById(companyId, id);
      return reply.send({ paymentVoucher });
    }
  );

  // 4. Create & Post Receipt Voucher (RV-YYYY-XXXX)
  app.post(
    '/vouchers/receipt',
    {
      preHandler: [authenticate, requirePermissions('invoicing.edit')],
      schema: {
        description: 'Issue a Receipt Voucher (Dr Cash/Bank, Cr AR 1200) optionally settling an Invoice',
        tags: ['Accounting & Vouchers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = createReceiptVoucherSchema.parse(request.body);
      const receiptVoucher = await VouchersService.createReceiptVoucher(companyId, userId, validated);
      return reply.status(201).send({ receiptVoucher });
    }
  );

  // 5. Create & Post Payment Voucher (PV-YYYY-XXXX)
  app.post(
    '/vouchers/payment',
    {
      preHandler: [authenticate, requireAnyPermission('purchases.pay', 'purchases.edit')],
      schema: {
        description: 'Issue a Payment Voucher (Dr AP 2010 / Expense, Cr Cash/Bank) optionally discharging a Purchase Bill',
        tags: ['Accounting & Vouchers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = createPaymentVoucherSchema.parse(request.body);
      const paymentVoucher = await VouchersService.createPaymentVoucher(companyId, userId, validated);
      return reply.status(201).send({ paymentVoucher });
    }
  );

  // 6. Void Receipt Voucher (Compensating GL reversal)
  app.post(
    '/vouchers/receipt/:id/void',
    {
      preHandler: [authenticate, requirePermissions('invoicing.edit')],
      schema: {
        description: 'Void a Receipt Voucher with compensating journal reversal and invoice balance restoration',
        tags: ['Accounting & Vouchers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const { id } = request.params as { id: string };
      const { reason } = voidVoucherSchema.parse(request.body || {});
      const receiptVoucher = await VouchersService.voidReceiptVoucher(companyId, userId, id, reason);
      return reply.send({ receiptVoucher });
    }
  );

  // 7. Void Payment Voucher (Compensating GL reversal)
  app.post(
    '/vouchers/payment/:id/void',
    {
      preHandler: [authenticate, requireAnyPermission('purchases.pay', 'purchases.edit')],
      schema: {
        description: 'Void a Payment Voucher with compensating journal reversal and bill balance restoration',
        tags: ['Accounting & Vouchers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const { id } = request.params as { id: string };
      const { reason } = voidVoucherSchema.parse(request.body || {});
      const paymentVoucher = await VouchersService.voidPaymentVoucher(companyId, userId, id, reason);
      return reply.send({ paymentVoucher });
    }
  );
};
