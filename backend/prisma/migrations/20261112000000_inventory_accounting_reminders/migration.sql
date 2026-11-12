-- AlterTable: Add configurable SKU prefix to companies (default 'PR' -> PR-XXX)
ALTER TABLE "companies"
ADD COLUMN "sku_prefix" TEXT NOT NULL DEFAULT 'PR';

-- AlterTable: Add optional reorder reminder date to products
ALTER TABLE "products"
ADD COLUMN "remind_at" DATE;

-- AlterTable: Add accounting payment split, journal linkage, and receipt attachment metadata to stock_movements
ALTER TABLE "stock_movements"
ADD COLUMN "payment_method" TEXT,
ADD COLUMN "cash_amount" DECIMAL(18,3),
ADD COLUMN "bank_amount" DECIMAL(18,3),
ADD COLUMN "credit_amount" DECIMAL(18,3),
ADD COLUMN "journal_entry_id" TEXT,
ADD COLUMN "receipt_file_name" TEXT,
ADD COLUMN "receipt_file_data" TEXT,
ADD COLUMN "note" TEXT;

-- CreateIndex
CREATE INDEX "stock_movements_journal_entry_id_idx" ON "stock_movements"("journal_entry_id");

-- AddForeignKey
ALTER TABLE "stock_movements"
ADD CONSTRAINT "stock_movements_journal_entry_id_fkey"
FOREIGN KEY ("journal_entry_id") REFERENCES "journal_entries"("id") ON DELETE SET NULL ON UPDATE CASCADE;
