import Decimal from 'decimal.js';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { BadRequestError, ConflictError, NotFoundError } from '../../core/errors/app.error.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';
import { assertTenantOwned, clampPagination } from '../../core/security/security.middleware.js';
import {
  CreateProductInput,
  UpdateProductInput,
  PurchaseReceiptInput,
  StockAdjustmentInput,
  CreateCategoryInput,
} from './inventory.schemas.js';

export class InventoryService {
  /**
   * List all products with stock status and valuation.
   */
  static async listProducts(companyId: string, search?: string, categoryId?: string) {
    const products = await rawPrisma.product.findMany({
      where: {
        companyId,
        isActive: true,
        ...(categoryId ? { categoryId } : {}),
        ...(search
          ? {
              OR: [
                { name: { contains: search, mode: 'insensitive' } },
                { sku: { contains: search, mode: 'insensitive' } },
                { barcode: { contains: search, mode: 'insensitive' } },
              ],
            }
          : {}),
      },
      include: {
        category: {
          select: { id: true, name: true },
        },
      },
      orderBy: { name: 'asc' },
    });

    return products.map((p) => {
      const stock = new Decimal(p.stockQuantity.toString());
      const cost = new Decimal(p.purchaseCost.toString());
      const threshold = new Decimal(p.reorderThreshold.toString());

      return {
        id: p.id,
        name: p.name,
        sku: p.sku,
        barcode: p.barcode,
        category: p.category?.name || 'Uncategorized',
        categoryId: p.categoryId,
        unit: p.unit,
        purchaseCost: cost.toNumber(),
        sellingPrice: new Decimal(p.sellingPrice.toString()).toNumber(),
        stockQuantity: stock.toNumber(),
        reorderThreshold: threshold.toNumber(),
        taxRate: new Decimal(p.taxRate.toString()).toNumber(),
        isLowStock: stock.lessThanOrEqualTo(threshold),
        totalValuation: BHDDecimal.roundBHD(stock.mul(cost)).toNumber(),
        isActive: p.isActive,
      };
    });
  }

  /**
   * Instant lookup by barcode or SKU (optimized for POS barcode scanners).
   */
  static async lookupBarcode(companyId: string, code: string) {
    const product = await rawPrisma.product.findFirst({
      where: {
        companyId,
        isActive: true,
        OR: [{ barcode: code }, { sku: code }],
      },
      include: {
        category: true,
      },
    });

    if (!product) {
      throw new NotFoundError('Product with barcode or SKU', code);
    }

    const stock = new Decimal(product.stockQuantity.toString());
    const threshold = new Decimal(product.reorderThreshold.toString());

    return {
      id: product.id,
      name: product.name,
      sku: product.sku,
      barcode: product.barcode,
      category: product.category?.name || 'Uncategorized',
      unit: product.unit,
      purchaseCost: new Decimal(product.purchaseCost.toString()).toNumber(),
      sellingPrice: new Decimal(product.sellingPrice.toString()).toNumber(),
      stockQuantity: stock.toNumber(),
      isLowStock: stock.lessThanOrEqualTo(threshold),
      taxRate: new Decimal(product.taxRate.toString()).toNumber(),
    };
  }

  /**
   * Create a new product.
   */
  static async createProduct(companyId: string, userId: string, input: CreateProductInput) {
    const existing = await rawPrisma.product.findUnique({
      where: { companyId_sku: { companyId, sku: input.sku } },
    });

    if (existing) {
      throw new ConflictError(`A product with SKU '${input.sku}' already exists.`);
    }

    if (input.barcode) {
      const existingBarcode = await rawPrisma.product.findFirst({
        where: { companyId, barcode: input.barcode },
      });
      if (existingBarcode) {
        throw new ConflictError(`A product with barcode '${input.barcode}' already exists.`);
      }
    }

    if (input.categoryId) {
      await assertTenantOwned(
        rawPrisma.productCategory.findFirst({ where: { id: input.categoryId, companyId } }),
        'Product Category',
        input.categoryId
      );
    }

    const cost = BHDDecimal.roundBHD(input.purchaseCost);
    const price = BHDDecimal.roundBHD(input.sellingPrice);
    const initialQty = new Decimal(input.initialStock);

    return rawPrisma.$transaction(async (tx) => {
      const product = await tx.product.create({
        data: {
          companyId,
          name: input.name,
          sku: input.sku,
          barcode: input.barcode,
          categoryId: input.categoryId,
          unit: input.unit,
          purchaseCost: cost.toNumber(),
          sellingPrice: price.toNumber(),
          stockQuantity: initialQty.toNumber(),
          reorderThreshold: input.reorderThreshold,
          taxRate: input.taxRate,
        },
        include: {
          category: true,
        },
      });

      // Record initial stock movement if positive initial stock provided
      if (initialQty.greaterThan(0)) {
        await tx.stockMovement.create({
          data: {
            companyId,
            productId: product.id,
            movementType: 'PURCHASE_RECEIPT',
            quantity: initialQty.toNumber(),
            costPerUnit: cost.toNumber(),
            totalCost: BHDDecimal.roundBHD(initialQty.mul(cost)).toNumber(),
            createdById: userId,
          },
        });
      }

      return product;
    });
  }

  /**
   * Update an existing product.
   */
  static async updateProduct(companyId: string, productId: string, input: UpdateProductInput) {
    const product = await rawPrisma.product.findFirst({
      where: { id: productId, companyId },
    });

    if (!product) {
      throw new NotFoundError('Product', productId);
    }

    if (input.categoryId) {
      await assertTenantOwned(
        rawPrisma.productCategory.findFirst({ where: { id: input.categoryId, companyId } }),
        'Product Category',
        input.categoryId
      );
    }

    const updated = await rawPrisma.product.update({
      where: { id: productId },
      data: {
        name: input.name,
        sku: input.sku,
        barcode: input.barcode,
        categoryId: input.categoryId,
        unit: input.unit,
        sellingPrice: input.sellingPrice !== undefined ? BHDDecimal.roundBHD(input.sellingPrice).toNumber() : undefined,
        reorderThreshold: input.reorderThreshold,
        taxRate: input.taxRate,
        isActive: input.isActive,
      },
      include: {
        category: true,
      },
    });

    return updated;
  }

  /**
   * Record goods received / stock purchase with Moving Weighted Average Cost (AVCO).
   */
  static async recordPurchaseReceipt(companyId: string, userId: string, input: PurchaseReceiptInput) {
    return rawPrisma.$transaction(async (tx) => {
      // 1. Fetch product with pessimistic lock
      const product = await tx.product.findFirst({
        where: { id: input.productId, companyId },
      });

      if (!product) {
        throw new NotFoundError('Product', input.productId);
      }

      if (input.supplierId) {
        await assertTenantOwned(
          tx.supplier.findFirst({ where: { id: input.supplierId, companyId } }),
          'Supplier',
          input.supplierId
        );
      }

      const currentQty = new Decimal(product.stockQuantity.toString());
      const currentCost = new Decimal(product.purchaseCost.toString());
      const receivedQty = new Decimal(input.quantityReceived);
      const purchaseCost = BHDDecimal.roundBHD(input.unitCost);

      // 2. Compute new Moving Weighted Average Cost (AVCO)
      const newAVCO = BHDDecimal.calculateNewAVCO(currentQty, currentCost, receivedQty, purchaseCost);
      const newTotalQty = currentQty.add(receivedQty);
      const movementTotalCost = BHDDecimal.roundBHD(receivedQty.mul(purchaseCost));

      // 3. Update Product stock and AVCO cost
      const updatedProduct = await tx.product.update({
        where: { id: product.id },
        data: {
          stockQuantity: newTotalQty.toNumber(),
          purchaseCost: newAVCO.toNumber(),
        },
      });

      // 4. Record Immutable Stock Movement
      const movement = await tx.stockMovement.create({
        data: {
          companyId,
          productId: product.id,
          movementType: 'PURCHASE_RECEIPT',
          quantity: receivedQty.toNumber(),
          costPerUnit: purchaseCost.toNumber(),
          totalCost: movementTotalCost.toNumber(),
          referenceId: input.referenceId,
          supplierId: input.supplierId,
          createdById: userId,
        },
      });

      return {
        product: {
          id: updatedProduct.id,
          name: updatedProduct.name,
          sku: updatedProduct.sku,
          previousStock: currentQty.toNumber(),
          newStock: newTotalQty.toNumber(),
          previousCost: currentCost.toNumber(),
          newCostAVCO: newAVCO.toNumber(),
        },
        movement,
      };
    });
  }

  /**
   * Record manual stock adjustment or damaged stock disposal.
   */
  static async recordStockAdjustment(companyId: string, userId: string, input: StockAdjustmentInput) {
    return rawPrisma.$transaction(async (tx) => {
      const product = await tx.product.findFirst({
        where: { id: input.productId, companyId },
      });

      if (!product) {
        throw new NotFoundError('Product', input.productId);
      }

      const currentQty = new Decimal(product.stockQuantity.toString());
      const newQty = new Decimal(input.newQuantity);
      const costPerUnit = new Decimal(product.purchaseCost.toString());

      // Calculate quantity difference
      const qtyDifference = newQty.sub(currentQty);
      const totalCost = BHDDecimal.roundBHD(qtyDifference.abs().mul(costPerUnit));

      // Update product stock
      const updated = await tx.product.update({
        where: { id: product.id },
        data: {
          stockQuantity: newQty.toNumber(),
        },
      });

      // Record movement
      const movement = await tx.stockMovement.create({
        data: {
          companyId,
          productId: product.id,
          movementType: input.reason,
          quantity: qtyDifference.toNumber(),
          costPerUnit: costPerUnit.toNumber(),
          totalCost: totalCost.toNumber(),
          createdById: userId,
        },
      });

      return {
        productId: updated.id,
        name: updated.name,
        previousStock: currentQty.toNumber(),
        newStock: newQty.toNumber(),
        difference: qtyDifference.toNumber(),
        movement,
      };
    });
  }

  /**
   * Get all products currently at or below their reorder threshold.
   */
  static async getLowStockProducts(companyId: string) {
    const products = await rawPrisma.product.findMany({
      where: { companyId, isActive: true },
      include: { category: true },
      orderBy: { stockQuantity: 'asc' },
    });

    return products
      .filter((p) => {
        const stock = new Decimal(p.stockQuantity.toString());
        const threshold = new Decimal(p.reorderThreshold.toString());
        return stock.lessThanOrEqualTo(threshold);
      })
      .map((p) => ({
        id: p.id,
        name: p.name,
        sku: p.sku,
        category: p.category?.name || 'Uncategorized',
        currentStock: new Decimal(p.stockQuantity.toString()).toNumber(),
        reorderThreshold: new Decimal(p.reorderThreshold.toString()).toNumber(),
        unit: p.unit,
      }));
  }

  /**
   * List historical stock movements audit trail.
   */
  static async listStockMovements(companyId: string, productId?: string, limit = 50, offset = 0) {
    const bounded = clampPagination(limit, offset);
    const [movements, total] = await Promise.all([
      rawPrisma.stockMovement.findMany({
        where: {
          companyId,
          ...(productId ? { productId } : {}),
        },
        include: {
          product: {
            select: { id: true, name: true, sku: true, unit: true },
          },
          supplier: {
            select: {
              id: true,
              name: true,
              contactPerson: true,
              email: true,
              phone: true,
              vatNumber: true,
              address: true,
            },
          },
          createdBy: {
            select: { id: true, fullName: true, email: true },
          },
        },
        orderBy: { timestamp: 'desc' },
        take: bounded.limit,
        skip: bounded.offset,
      }),
      rawPrisma.stockMovement.count({
        where: {
          companyId,
          ...(productId ? { productId } : {}),
        },
      }),
    ]);

    return {
      total,
      limit: bounded.limit,
      offset: bounded.offset,
      movements,
    };
  }

  /**
   * Suppliers Management
   */
  static async listSuppliers(companyId: string) {
    return rawPrisma.supplier.findMany({
      where: { companyId },
      include: {
        _count: {
          select: { purchaseBills: true, expenses: true, stockMovements: true },
        },
      },
      orderBy: { name: 'asc' },
    });
  }

  static async getSupplierById(companyId: string, supplierId: string) {
    const supplier = await rawPrisma.supplier.findFirst({
      where: { id: supplierId, companyId },
      include: {
        purchaseBills: {
          take: 10,
          orderBy: { billDate: 'desc' },
        },
        stockMovements: {
          take: 10,
          orderBy: { timestamp: 'desc' },
          include: {
            product: { select: { id: true, name: true, sku: true } },
          },
        },
      },
    });

    if (!supplier) {
      throw new NotFoundError('Supplier', supplierId);
    }

    return supplier;
  }

  static async createSupplier(
    companyId: string,
    input: {
      name: string;
      contactPerson?: string;
      email?: string;
      phone?: string;
      vatNumber?: string;
      address?: string;
    }
  ) {
    return rawPrisma.supplier.create({
      data: {
        companyId,
        name: input.name,
        contactPerson: input.contactPerson,
        email: input.email || null,
        phone: input.phone,
        vatNumber: input.vatNumber,
        address: input.address,
      },
    });
  }

  static async updateSupplier(
    companyId: string,
    supplierId: string,
    input: {
      name?: string;
      contactPerson?: string;
      email?: string;
      phone?: string;
      vatNumber?: string;
      address?: string;
    }
  ) {
    const existing = await rawPrisma.supplier.findFirst({
      where: { id: supplierId, companyId },
    });

    if (!existing) {
      throw new NotFoundError('Supplier', supplierId);
    }

    return rawPrisma.supplier.update({
      where: { id: existing.id },
      data: {
        ...(input.name ? { name: input.name } : {}),
        ...(input.contactPerson !== undefined ? { contactPerson: input.contactPerson } : {}),
        ...(input.email !== undefined ? { email: input.email || null } : {}),
        ...(input.phone !== undefined ? { phone: input.phone } : {}),
        ...(input.vatNumber !== undefined ? { vatNumber: input.vatNumber } : {}),
        ...(input.address !== undefined ? { address: input.address } : {}),
      },
    });
  }

  /**
   * Categories CRUD
   */
  static async createCategory(companyId: string, input: CreateCategoryInput) {
    const existing = await rawPrisma.productCategory.findUnique({
      where: { companyId_name: { companyId, name: input.name } },
    });

    if (existing) {
      throw new ConflictError(`Category '${input.name}' already exists.`);
    }

    if (input.parentId) {
      await assertTenantOwned(
        rawPrisma.productCategory.findFirst({ where: { id: input.parentId, companyId } }),
        'Parent Product Category',
        input.parentId
      );
    }

    return rawPrisma.productCategory.create({
      data: {
        companyId,
        name: input.name,
        parentId: input.parentId,
      },
    });
  }

  static async listCategories(companyId: string) {
    return rawPrisma.productCategory.findMany({
      where: { companyId },
      include: {
        _count: {
          select: { products: true },
        },
      },
      orderBy: { name: 'asc' },
    });
  }
}
