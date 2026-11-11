-- Incremental V1 Schema Migration: adds commerce, audit, and release governance models missing from init_28_tables.

-- CreateEnum
CREATE TYPE "BillStatus" AS ENUM ('DRAFT', 'PENDING', 'PAID', 'OVERDUE', 'CANCELLED');

-- CreateEnum
CREATE TYPE "PaymentSource" AS ENUM ('CASH', 'BANK', 'CREDIT');

-- CreateEnum
CREATE TYPE "RecurringFrequency" AS ENUM ('DAILY', 'WEEKLY', 'MONTHLY', 'QUARTERLY', 'YEARLY');

-- CreateEnum
CREATE TYPE "RecurringStatus" AS ENUM ('ACTIVE', 'PAUSED', 'CANCELLED');

-- CreateEnum
CREATE TYPE "ReleaseSeverity" AS ENUM ('OPTIONAL', 'RECOMMENDED', 'CRITICAL');

-- AlterTable
ALTER TABLE "companies"
  ADD COLUMN "address" TEXT,
  ADD COLUMN "invoice_settings" JSONB;

-- AlterTable
ALTER TABLE "invitations"
  ADD COLUMN "membership_expires_at" TIMESTAMP(3);

-- AlterTable
ALTER TABLE "stock_movements"
  ADD COLUMN "supplier_id" TEXT;

-- CreateTable
CREATE TABLE "journal_edit_audits" (
    "id" TEXT NOT NULL,
    "journal_entry_id" TEXT NOT NULL,
    "edited_by_id" TEXT NOT NULL,
    "timestamp" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "reason_note" TEXT NOT NULL,
    "previous_snapshot" JSONB NOT NULL,
    "new_snapshot" JSONB NOT NULL,

    CONSTRAINT "journal_edit_audits_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "recurring_expenses" (
    "id" TEXT NOT NULL,
    "company_id" TEXT NOT NULL,
    "title" TEXT NOT NULL,
    "category_id" TEXT NOT NULL,
    "description" TEXT NOT NULL,
    "amount" DECIMAL(18,3) NOT NULL,
    "tax_rate" DECIMAL(5,4) NOT NULL DEFAULT 0.10,
    "payment_source" "PaymentSource" NOT NULL DEFAULT 'BANK',
    "frequency" "RecurringFrequency" NOT NULL DEFAULT 'MONTHLY',
    "last_expense_date" DATE,
    "next_expense_date" DATE NOT NULL,
    "status" "RecurringStatus" NOT NULL DEFAULT 'ACTIVE',
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "recurring_expenses_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "purchase_bills" (
    "id" TEXT NOT NULL,
    "company_id" TEXT NOT NULL,
    "bill_number" TEXT NOT NULL,
    "supplier_id" TEXT NOT NULL,
    "bill_date" DATE NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "due_date" DATE NOT NULL,
    "subtotal" DECIMAL(18,3) NOT NULL,
    "tax_amount" DECIMAL(18,3) NOT NULL DEFAULT 0,
    "total_amount" DECIMAL(18,3) NOT NULL,
    "paid_amount" DECIMAL(18,3) NOT NULL DEFAULT 0,
    "status" "BillStatus" NOT NULL DEFAULT 'PENDING',
    "payment_source" "PaymentSource" NOT NULL DEFAULT 'CREDIT',
    "expense_account_id" TEXT,
    "journal_entry_id" TEXT,
    "created_by" TEXT NOT NULL,
    "notes" TEXT,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "purchase_bills_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "purchase_bill_items" (
    "id" TEXT NOT NULL,
    "purchase_bill_id" TEXT NOT NULL,
    "product_id" TEXT,
    "description" TEXT NOT NULL,
    "quantity" DECIMAL(18,3) NOT NULL,
    "unit_cost" DECIMAL(18,3) NOT NULL,
    "tax_rate" DECIMAL(5,4) NOT NULL DEFAULT 0.10,
    "tax_amount" DECIMAL(18,3) NOT NULL DEFAULT 0,
    "line_total" DECIMAL(18,3) NOT NULL,

    CONSTRAINT "purchase_bill_items_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "platform_admins" (
    "id" TEXT NOT NULL,
    "email" TEXT NOT NULL,
    "full_name" TEXT NOT NULL,
    "password_hash" TEXT NOT NULL,
    "is_mfa_enabled" BOOLEAN NOT NULL DEFAULT false,
    "mfa_secret" TEXT,
    "is_active" BOOLEAN NOT NULL DEFAULT true,
    "last_login_at" TIMESTAMP(3),
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "platform_admins_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "app_releases" (
    "id" TEXT NOT NULL,
    "platform" TEXT NOT NULL DEFAULT 'windows',
    "version" TEXT NOT NULL,
    "min_required_version" TEXT NOT NULL,
    "severity" "ReleaseSeverity" NOT NULL DEFAULT 'OPTIONAL',
    "grace_hours" INTEGER NOT NULL DEFAULT 72,
    "lock_after_utc" TIMESTAMP(3),
    "download_url" TEXT NOT NULL,
    "sha256" TEXT NOT NULL,
    "signature" TEXT NOT NULL,
    "release_notes" TEXT,
    "is_active" BOOLEAN NOT NULL DEFAULT true,
    "published_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "published_by_id" TEXT,

    CONSTRAINT "app_releases_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "journal_edit_audits_journal_entry_id_timestamp_idx" ON "journal_edit_audits"("journal_entry_id", "timestamp");

-- CreateIndex
CREATE INDEX "stock_movements_supplier_id_idx" ON "stock_movements"("supplier_id");

-- CreateIndex
CREATE INDEX "recurring_expenses_company_id_status_next_expense_date_idx" ON "recurring_expenses"("company_id", "status", "next_expense_date");

-- CreateIndex
CREATE INDEX "purchase_bills_company_id_status_idx" ON "purchase_bills"("company_id", "status");

-- CreateIndex
CREATE INDEX "purchase_bills_company_id_bill_date_idx" ON "purchase_bills"("company_id", "bill_date");

-- CreateIndex
CREATE UNIQUE INDEX "purchase_bills_company_id_bill_number_key" ON "purchase_bills"("company_id", "bill_number");

-- CreateIndex
CREATE UNIQUE INDEX "platform_admins_email_key" ON "platform_admins"("email");

-- CreateIndex
CREATE INDEX "app_releases_platform_is_active_published_at_idx" ON "app_releases"("platform", "is_active", "published_at");

-- CreateIndex
CREATE UNIQUE INDEX "app_releases_platform_version_key" ON "app_releases"("platform", "version");

-- AddForeignKey
ALTER TABLE "journal_edit_audits" ADD CONSTRAINT "journal_edit_audits_journal_entry_id_fkey" FOREIGN KEY ("journal_entry_id") REFERENCES "journal_entries"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "journal_edit_audits" ADD CONSTRAINT "journal_edit_audits_edited_by_id_fkey" FOREIGN KEY ("edited_by_id") REFERENCES "users"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "stock_movements" ADD CONSTRAINT "stock_movements_supplier_id_fkey" FOREIGN KEY ("supplier_id") REFERENCES "suppliers"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "recurring_expenses" ADD CONSTRAINT "recurring_expenses_company_id_fkey" FOREIGN KEY ("company_id") REFERENCES "companies"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "recurring_expenses" ADD CONSTRAINT "recurring_expenses_category_id_fkey" FOREIGN KEY ("category_id") REFERENCES "expense_categories"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "purchase_bills" ADD CONSTRAINT "purchase_bills_company_id_fkey" FOREIGN KEY ("company_id") REFERENCES "companies"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "purchase_bills" ADD CONSTRAINT "purchase_bills_supplier_id_fkey" FOREIGN KEY ("supplier_id") REFERENCES "suppliers"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "purchase_bills" ADD CONSTRAINT "purchase_bills_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "users"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "purchase_bills" ADD CONSTRAINT "purchase_bills_expense_account_id_fkey" FOREIGN KEY ("expense_account_id") REFERENCES "accounts"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "purchase_bills" ADD CONSTRAINT "purchase_bills_journal_entry_id_fkey" FOREIGN KEY ("journal_entry_id") REFERENCES "journal_entries"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "purchase_bill_items" ADD CONSTRAINT "purchase_bill_items_purchase_bill_id_fkey" FOREIGN KEY ("purchase_bill_id") REFERENCES "purchase_bills"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "purchase_bill_items" ADD CONSTRAINT "purchase_bill_items_product_id_fkey" FOREIGN KEY ("product_id") REFERENCES "products"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "app_releases" ADD CONSTRAINT "app_releases_published_by_id_fkey" FOREIGN KEY ("published_by_id") REFERENCES "platform_admins"("id") ON DELETE SET NULL ON UPDATE CASCADE;
