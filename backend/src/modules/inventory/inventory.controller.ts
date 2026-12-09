import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { ForbiddenError } from '../../core/errors/app.error.js';
import { InventoryService } from './inventory.service.js';
import {
  createProductSchema,
  updateProductSchema,
  purchaseReceiptSchema,
  stockAdjustmentSchema,
  unifiedStockLogSchema,
  updateStockMovementSchema,
  createCategorySchema,
  createSupplierSchema,
  updateSupplierSchema,
} from './inventory.schemas.js';
import { authenticate, requireAnyPermission, requirePermissions } from '../rbac/rbac.guard.js';
import { clampPagination } from '../../core/security/security.middleware.js';

export const inventoryRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  // 1. List Products
  app.get(
    '/products',
    {
      preHandler: [authenticate, requirePermissions('inventory.view')],
      schema: {
        description: 'List products with current stock, low stock alert status, and AVCO total valuation',
        tags: ['Inventory & Products'],
        security: [{ bearerAuth: [] }],
        querystring: {
          type: 'object',
          properties: {
            search: { type: 'string', description: 'Filter by name, SKU, or barcode' },
            categoryId: { type: 'string', format: 'uuid' },
            archivedOnly: { type: 'boolean', description: 'When true, list archived (inactive) products' },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const { search, categoryId, archivedOnly } = request.query as {
        search?: string;
        categoryId?: string;
        archivedOnly?: boolean | string;
      };
      const isArchived = archivedOnly === true || archivedOnly === 'true';
      const products = await InventoryService.listProducts(companyId, search, categoryId, isArchived);
      return reply.send({ products });
    }
  );

  // 2. Barcode / SKU Instant Lookup
  app.get(
    '/products/barcode/:code',
    {
      preHandler: [authenticate, requirePermissions('inventory.view')],
      schema: {
        description: 'Instant barcode or SKU lookup for POS barcode scanners',
        tags: ['Inventory & Products'],
        security: [{ bearerAuth: [] }],
        params: {
          type: 'object',
          required: ['code'],
          properties: {
            code: { type: 'string', example: '6084001234567' },
          },
        },
      },
    },
    async (request, reply) => {
      const { code } = request.params as { code: string };
      const companyId = request.tenantContext!.companyId;
      const product = await InventoryService.lookupBarcode(companyId, code);
      return reply.send({ product });
    }
  );

  // 3. Create Product
  app.post(
    '/products',
    {
      preHandler: [authenticate, requirePermissions('inventory.create')],
      schema: {
        description: 'Create a new product with optional initial stock level and barcode',
        tags: ['Inventory & Products'],
        security: [{ bearerAuth: [] }],
        body: {
          type: 'object',
          required: ['name', 'sku', 'sellingPrice'],
          properties: {
            name: { type: 'string', example: 'Specialty Espresso Beans 1kg' },
            sku: { type: 'string', example: 'ESP-1KG' },
            barcode: { type: 'string', example: '6084001234567' },
            categoryId: { type: 'string', format: 'uuid' },
            unit: { type: 'string', default: 'pcs' },
            purchaseCost: { type: 'number', example: 4.5, default: 0 },
            sellingPrice: { type: 'number', example: 9.0 },
            initialStock: { type: 'number', example: 50, default: 0 },
            reorderThreshold: { type: 'number', example: 10, default: 5 },
            taxRate: { type: 'number', example: 0.1, default: 0.1 },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = createProductSchema.parse(request.body);
      const result = await InventoryService.createProduct(companyId, userId, validated);
      return reply.status(201).send(result);
    }
  );

  // 4. Update Product
  app.patch(
    '/products/:id',
    {
      preHandler: [authenticate, requirePermissions('inventory.edit')],
      schema: {
        description: 'Update product details, selling price, barcode, or active status',
        tags: ['Inventory & Products'],
        security: [{ bearerAuth: [] }],
        params: {
          type: 'object',
          required: ['id'],
          properties: {
            id: { type: 'string', format: 'uuid' },
          },
        },
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const validated = updateProductSchema.parse(request.body);
      const updated = await InventoryService.updateProduct(companyId, id, validated);
      return reply.send({ product: updated });
    }
  );

  // 5. Purchase Receipt (AVCO Valuation)
  app.post(
    '/inventory/purchase-receipt',
    {
      preHandler: [authenticate, requirePermissions('inventory.adjust')],
      schema: {
        description: 'Receive stock purchase and recalculate Moving Weighted Average Cost (AVCO)',
        tags: ['Inventory & Products'],
        security: [{ bearerAuth: [] }],
        body: {
          type: 'object',
          required: ['productId', 'quantityReceived', 'unitCost'],
          properties: {
            productId: { type: 'string', format: 'uuid' },
            quantityReceived: { type: 'number', example: 20 },
            unitCost: { type: 'number', example: 5.0 },
            referenceId: { type: 'string', example: 'PO-2026-001' },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = purchaseReceiptSchema.parse(request.body);
      const result = await InventoryService.recordPurchaseReceipt(companyId, userId, validated);
      return reply.status(201).send(result);
    }
  );

  // 6. Manual Stock Adjustment & Waste
  app.post(
    '/inventory/adjust',
    {
      preHandler: [authenticate, requirePermissions('inventory.adjust')],
      schema: {
        description: 'Record manual inventory physical count adjustment or damaged stock loss',
        tags: ['Inventory & Products'],
        security: [{ bearerAuth: [] }],
        body: {
          type: 'object',
          required: ['productId', 'newQuantity', 'reason'],
          properties: {
            productId: { type: 'string', format: 'uuid' },
            newQuantity: { type: 'number', example: 45 },
            reason: { type: 'string', enum: ['MANUAL_ADJUSTMENT', 'DAMAGE_LOSS'], example: 'DAMAGE_LOSS' },
            note: { type: 'string', example: 'Water damage in storeroom' },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = stockAdjustmentSchema.parse(request.body);
      const result = await InventoryService.recordStockAdjustment(companyId, userId, validated);
      return reply.send(result);
    }
  );

  // 7. Low Stock Alerts
  app.get(
    '/inventory/low-stock',
    {
      preHandler: [authenticate, requirePermissions('inventory.view')],
      schema: {
        description: 'Get all items that have reached or dropped below their reorder threshold',
        tags: ['Inventory & Products'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const items = await InventoryService.getLowStockProducts(companyId);
      return reply.send({ count: items.length, items });
    }
  );

  // 8. Stock Movement History
  app.get(
    '/inventory/movements',
    {
      preHandler: [authenticate, requirePermissions('inventory.view')],
      schema: {
        description: 'Chronological audit trail of all inventory additions, sales, and adjustments',
        tags: ['Inventory & Products'],
        security: [{ bearerAuth: [] }],
        querystring: {
          type: 'object',
          properties: {
            productId: { type: 'string', format: 'uuid' },
            limit: { type: 'integer', default: 50 },
            offset: { type: 'integer', default: 0 },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const { productId, limit, offset } = request.query as {
        productId?: string;
        limit?: number;
        offset?: number;
      };
      const bounded = clampPagination(limit, offset);
      const result = await InventoryService.listStockMovements(
        companyId,
        productId,
        bounded.limit,
        bounded.offset
      );
      return reply.send(result);
    }
  );

  // 8b. Unified Stock Intake / Movement (New Product OR Existing Product Purchase / Adjustment)
  app.post(
    '/inventory/stock-log',
    {
      preHandler: [authenticate, requireAnyPermission('inventory.create', 'inventory.adjust')],
      schema: {
        description:
          'Unified stock log: create a new product with initial stock intake + accounting journal OR record purchase receipt / adjustment for an existing product',
        tags: ['Inventory & Products'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const perms = new Set(request.tenantContext!.permissions);
      const validated = unifiedStockLogSchema.parse(request.body);

      if (validated.mode === 'NEW_PRODUCT' && !perms.has('inventory.create')) {
        throw new ForbiddenError('Access denied. inventory.create permission is required to add new products.');
      }
      if (validated.mode === 'EXISTING_PRODUCT' && !perms.has('inventory.adjust')) {
        throw new ForbiddenError('Access denied. inventory.adjust permission is required to update stock levels.');
      }

      const result = await InventoryService.logUnifiedStockMovement(companyId, userId, validated);
      return reply.status(201).send(result);
    }
  );

  // 8c. Lazy-load Stock Movement Receipt Attachment
  app.get(
    '/inventory/movements/:id/receipt',
    {
      preHandler: [authenticate, requirePermissions('inventory.view')],
      schema: {
        description: 'Fetch attached supplier invoice/bill image or PDF payload for a stock movement',
        tags: ['Inventory & Products'],
        security: [{ bearerAuth: [] }],
        params: {
          type: 'object',
          required: ['id'],
          properties: {
            id: { type: 'string', format: 'uuid' },
          },
        },
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const receipt = await InventoryService.getMovementReceipt(companyId, id);
      return reply.send({ receipt });
    }
  );

  // 8d. Edit Stock Movement (Atomic stock + linked JournalEntry sync + audit)
  app.patch(
    '/inventory/movements/:id',
    {
      preHandler: [authenticate, requirePermissions('inventory.adjust')],
      schema: {
        description: 'Edit a stock movement entry safely (adjusts product stock and updates linked ledger journal entry)',
        tags: ['Inventory & Products'],
        security: [{ bearerAuth: [] }],
        params: {
          type: 'object',
          required: ['id'],
          properties: {
            id: { type: 'string', format: 'uuid' },
          },
        },
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = updateStockMovementSchema.parse(request.body);
      const result = await InventoryService.editStockMovement(companyId, userId, id, validated);
      return reply.send(result);
    }
  );

  // 8e. Delete Stock Movement (Restores stock & posts compensating IFRS reversal journal entry)
  app.delete(
    '/inventory/movements/:id',
    {
      preHandler: [authenticate, requirePermissions('inventory.adjust')],
      schema: {
        description: 'Delete a stock movement and post an IFRS-safe compensating reversal entry to the ledger',
        tags: ['Inventory & Products'],
        security: [{ bearerAuth: [] }],
        params: {
          type: 'object',
          required: ['id'],
          properties: {
            id: { type: 'string', format: 'uuid' },
          },
        },
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const body = (request.body ?? {}) as { reason?: string };
      const result = await InventoryService.deleteStockMovement(companyId, userId, id, body.reason);
      return reply.send(result);
    }
  );

  // 9. Categories
  app.get(
    '/inventory/categories',
    {
      preHandler: [authenticate, requirePermissions('inventory.view')],
      schema: {
        description: 'Get product categories with product counts',
        tags: ['Inventory & Products'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const categories = await InventoryService.listCategories(companyId);
      return reply.send({ categories });
    }
  );

  app.post(
    '/inventory/categories',
    {
      preHandler: [authenticate, requirePermissions('inventory.create')],
      schema: {
        description: 'Create a new product category',
        tags: ['Inventory & Products'],
        security: [{ bearerAuth: [] }],
        body: {
          type: 'object',
          required: ['name'],
          properties: {
            name: { type: 'string', example: 'Beverages' },
            parentId: { type: 'string', format: 'uuid' },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const validated = createCategorySchema.parse(request.body);
      const category = await InventoryService.createCategory(companyId, validated);
      return reply.status(201).send({ category });
    }
  );

  // 10. Suppliers CRUD
  app.get(
    '/suppliers',
    {
      preHandler: [authenticate, requirePermissions('inventory.suppliers')],
      schema: {
        description: 'List suppliers / vendors with linked movement and bill counts',
        tags: ['Inventory & Products'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const suppliers = await InventoryService.listSuppliers(companyId);
      return reply.send({ count: suppliers.length, suppliers });
    }
  );

  app.get(
    '/suppliers/:id',
    {
      preHandler: [authenticate, requirePermissions('inventory.suppliers')],
      schema: {
        description: 'Get supplier details (Contact person, company name, phone, email, VAT number)',
        tags: ['Inventory & Products'],
        security: [{ bearerAuth: [] }],
        params: {
          type: 'object',
          required: ['id'],
          properties: {
            id: { type: 'string', format: 'uuid' },
          },
        },
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const supplier = await InventoryService.getSupplierById(companyId, id);
      return reply.send({ supplier });
    }
  );

  app.post(
    '/suppliers',
    {
      preHandler: [authenticate, requirePermissions('inventory.suppliers')],
      schema: {
        description: 'Create a new supplier / vendor record',
        tags: ['Inventory & Products'],
        security: [{ bearerAuth: [] }],
        body: {
          type: 'object',
          required: ['name'],
          properties: {
            name: { type: 'string', example: 'Delmon Coffee Roasters W.L.L.' },
            contactPerson: { type: 'string', example: 'Jasim Al-Rowaie' },
            email: { type: 'string', format: 'email', example: 'supply@delmon.bh' },
            phone: { type: 'string', example: '+973 17820011' },
            vatNumber: { type: 'string', example: '200018827300002' },
            address: { type: 'string', example: 'Building 14, Road 2801, Al-Seef 428' },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const validated = createSupplierSchema.parse(request.body);
      const supplier = await InventoryService.createSupplier(companyId, validated);
      return reply.status(201).send({ supplier });
    }
  );

  app.patch(
    '/suppliers/:id',
    {
      preHandler: [authenticate, requirePermissions('inventory.suppliers')],
      schema: {
        description: 'Update vendor profile, contact person, or tax details',
        tags: ['Inventory & Products'],
        security: [{ bearerAuth: [] }],
        params: {
          type: 'object',
          required: ['id'],
          properties: {
            id: { type: 'string', format: 'uuid' },
          },
        },
        body: {
          type: 'object',
          properties: {
            name: { type: 'string' },
            contactPerson: { type: 'string' },
            email: { type: 'string', format: 'email' },
            phone: { type: 'string' },
            vatNumber: { type: 'string' },
            address: { type: 'string' },
          },
        },
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const validated = updateSupplierSchema.parse(request.body);
      const supplier = await InventoryService.updateSupplier(companyId, id, validated);
      return reply.send({ supplier });
    }
  );
};
