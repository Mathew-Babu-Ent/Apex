-- AlterTable: Add customer categories, payables balance, notes, and active status
ALTER TABLE "customers"
ADD COLUMN "category" TEXT NOT NULL DEFAULT 'CUSTOMER',
ADD COLUMN "payables_balance" DECIMAL(18,3) NOT NULL DEFAULT 0,
ADD COLUMN "notes" TEXT,
ADD COLUMN "is_active" BOOLEAN NOT NULL DEFAULT true;

-- CreateIndex
CREATE INDEX "customers_company_id_category_idx" ON "customers"("company_id", "category");

-- AlterTable: Make Invoice.customer_id nullable for walk-in POS receipts and track invoice_type + notes
ALTER TABLE "invoices"
ALTER COLUMN "customer_id" DROP NOT NULL;

ALTER TABLE "invoices"
ADD COLUMN "invoice_type" TEXT NOT NULL DEFAULT 'SALES',
ADD COLUMN "notes" TEXT;

-- AlterTable: Add File Explorer attachment fields to expenses
ALTER TABLE "expenses"
ADD COLUMN "receipt_file_name" TEXT,
ADD COLUMN "receipt_file_data" TEXT;
