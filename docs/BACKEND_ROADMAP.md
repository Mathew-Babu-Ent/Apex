# APEX Backend Roadmap & Division of Responsibilities

**Product:** Apex — Integrated Business Management, POS & Financial OS  
**Target Market:** Bahrain (BHD, 3-decimal precision, 10% VAT, NBR compliance)  
**Architecture:** Node.js (TypeScript) + Fastify + PostgreSQL 16 + Prisma ORM + Redis  
**Document Purpose:** Clear definition of tasks across phases, establishing exact roles for the AI Engineer (Antigravity) and the Lead Developer / Product Owner (You).

---

## 1. Summary of Roles

| Role | Primary Responsibilities |
| :--- | :--- |
| **Antigravity (AI Backend Engineer)** | • Writes all production backend TypeScript code, schemas, and configurations.<br>• Implements the Central Transaction Engine and double-entry accounting formulas.<br>• Creates all 28 database tables, SQL constraints, triggers, and seed scripts.<br>• Sets up API routes, Fastify middleware, RBAC guards, and Swagger/OpenAPI docs.<br>• Provides automated unit, integration, and E2E verification test suites. |
| **User (Lead Developer / Product Owner)** | • Decides on PostgreSQL environment (local Docker vs. cloud provider like Supabase/Neon).<br>• Reviews & validates business rules (e.g. VAT rate, account names, role hierarchy).<br>• Runs the database / environment containers on the host machine.<br>• Integrates the Flutter frontend screens with the new REST endpoints.<br>• Conducts milestone reviews and executes acceptance tests. |

---

## 2. Phase-by-Phase Breakdown

```mermaid
flowchart TD
    P0["Phase 0: Environment & DB Setup"] --> P1["Phase 1: Project Scaffolding & Core Engine"]
    P1 --> P2["Phase 2: Relational Schema (28 Tables) & Seeder"]
    P2 --> P3["Phase 3: Auth, JIT Memberships & Discord RBAC"]
    P3 --> P4["Phase 4: Central Transaction Engine & Accounting"]
    P4 --> P5["Phase 5: Inventory Engine & AVCO Valuation"]
    P5 --> P6["Phase 6: POS Engine, Shifts & NBR Invoicing"]
    P6 --> P7["Phase 7: General Ledger Reports & Dashboard Analytics"]
    P7 --> P8["Phase 8: Reliability (Outbox, Audit) & E2E MVP"]
```

---

### Phase 0: Environment & Database Target Selection
*Goal: Prepare the database and runtime target for local development and cloud readiness.*

* **Antigravity Tasks:**
  1. Generate `backend/docker-compose.yml` configured for PostgreSQL 16 Alpine and Redis 7 Alpine with persistent health checks.
  2. Create `backend/.env.example` with documented environment variables (`DATABASE_URL`, `REDIS_URL`, `JWT_SECRET`, `PORT`).
* **Your Tasks:**
  1. Decide whether to run PostgreSQL via:
     * **Option A (Local Docker):** Start Docker Desktop and run `docker compose up -d` in `backend/`.
     * **Option B (Cloud Supabase/Neon):** Create a free project on Supabase or Neon and copy the connection string.
  2. Create `backend/.env` from `.env.example` and fill in the database URL.
* **Verification:** Database is reachable and accepting connections on port 5432 (or cloud host).

---

### Phase 1: Project Scaffolding, Core Infrastructure & Swagger
*Goal: Initialize a clean, robust TypeScript Fastify application with developer visibility tools.*

* **Antigravity Tasks:**
  1. Initialize `backend/` with `package.json`, strict `tsconfig.json`, and all production dependencies.
  2. Implement `src/core/context/tenant.context.ts` using `AsyncLocalStorage` to store `companyId`, `userId`, and `roles`.
  3. Implement `src/core/math/decimal.util.ts` (`BHDDecimal`) guaranteeing strict 3-decimal rounding for Bahraini Dinar without floating-point errors.
  4. Implement `src/core/errors/` with RFC 7807 standardized HTTP exception classes.
  5. Configure Fastify with CORS, Swagger (`@fastify/swagger` + `@fastify/swagger-ui`), and Pino structured logger.
  6. Create application entrypoint `src/server.ts` and healthcheck endpoint (`GET /health`).
* **Your Tasks:**
  1. Review `package.json` scripts (`npm run dev`, `npm run build`, `npm test`).
  2. Run `npm install` inside `backend/`.
  3. Start the dev server (`npm run dev`) and visit `http://localhost:3000/docs` to see the live Swagger UI.
* **Deliverables:** Operational Fastify server with interactive Swagger documentation.

---

### Phase 2: Relational Schema (28 Tables), SQL Trigger & Seeding
*Goal: Build the complete PostgreSQL database structure with financial integrity guards.*

* **Antigravity Tasks:**
  1. Write `backend/prisma/schema.prisma` with all 28 tables across all 7 domains:
     * Auth & RBAC (8 tables)
     * Accounting (3 tables)
     * Inventory (4 tables)
     * POS & Sales (5 tables)
     * Invoicing & Sequences (3 tables)
     * Expenses (2 tables)
     * Reliability & Auditing (3 tables)
  2. Create custom migration script with deferred PostgreSQL trigger enforcing $\sum \text{Debit} = \sum \text{Credit}$ on `journal_lines`.
  3. Write `backend/prisma/seed.ts`:
     * Default Bahrain Chart of Accounts (Assets 1000s, Liabilities 2000s, Equity 3000s, Revenue 4000s, COGS 5000s, Expenses 6000s).
     * System permissions matching the Flutter app's `mock_data.dart`.
     * System default roles (`Owner`, `Administrator`, `Manager`, `Cashier`, `Accountant`, `Inventory Manager`, `Employee`).
* **Your Tasks:**
  1. Run `npx prisma migrate dev --name init_28_tables` to execute the migration against your database.
  2. Run `npx prisma db seed` to populate initial accounting and role catalogs.
  3. Optionally open Prisma Studio (`npx prisma studio`) to visually inspect the tables.
* **Deliverables:** Fully migrated PostgreSQL database with all tables, constraints, and default data.

---

### Phase 3: Authentication, JIT Expiring Memberships & Discord RBAC
*Goal: Secure multi-tenant onboarding, JWT issuance, TOTP MFA, and expiring accountant access.*

* **Antigravity Tasks:**
  1. Implement `src/modules/auth/`:
     * Company registration: creates tenant, owner user, default role assignment, and seeds company accounts.
     * User login with password hashing (bcrypt) and JWT generation.
     * TOTP Multi-Factor Authentication setup & verification (`otplib`).
  2. Implement `src/modules/members/`:
     * Employee invitation system (`invitations`) with single-use tokens.
     * **JIT Expiring Access:** Membership verification middleware checking `expires_at`.
  3. Implement `src/modules/rbac/`:
     * Role management CRUD (custom names, badge colors, priority rankings).
     * Permission guard middleware (`@RequirePermissions('sales.create')`).
* **Your Tasks:**
  1. Test company registration and login via the Swagger UI (`/docs`).
  2. Test creating an expiring membership (e.g. 30-day accountant access) and verify rejection after simulated expiry.
  3. Start replacing Flutter's mock authentication logic with real HTTP calls to `/api/v1/auth/login`.
* **Deliverables:** Working Auth, dynamic Discord-style roles, and temporary staff access control.

---

### Phase 4: Central Transaction Engine & Accounting Core
*Goal: The financial heart of Apex — translating business events into balanced, immutable ledger entries.*

* **Antigravity Tasks:**
  1. Implement `src/modules/transactions/`:
     * `TransactionEngine` service with `executeTransaction(event)`.
     * Rule registry supporting versioned rules (`TransactionRuleVersion`).
     * Implementation of standard accounting rules:
       * `SALE_CASH_V1`: Debit Cash (1010), Credit Sales (4010), Credit VAT Output (2100), Debit COGS (5010), Credit Inventory (1300).
       * `SALE_CREDIT_V1`: Debit Accounts Receivable (1200).
       * `SALE_REFUND_V1`: Reversing entries and inventory restoration.
       * `EXPENSE_V1`: Direct operating expense recognition.
  2. Implement `src/modules/accounting/`:
     * `JournalService`: Posting entries within `prisma.$transaction(..., { isolationLevel: 'Serializable' })`.
     * Strict debit = credit balance assertion before commit.
     * Reversal-only correction mechanism (no deleting/updating posted entries).
* **Your Tasks:**
  1. Review the account debit/credit mappings in the transaction rules to ensure alignment with your accountant's requirements.
  2. Run automated accounting tests: `npm test tests/unit/transaction-rules.test.ts`.
* **Deliverables:** Automated double-entry transaction engine capable of posting balanced ledger entries.

---

### Phase 5: Inventory Engine & AVCO Valuation
*Goal: Product catalog management with moving weighted average cost tracking.*

* **Antigravity Tasks:**
  1. Implement `src/modules/inventory/`:
     * Product CRUD with SKU and barcode indexing.
     * Barcode lookup endpoint (`GET /api/v1/products/barcode/:code`) optimized for POS scanners.
     * Moving Weighted Average Cost (AVCO) calculation service for stock purchases.
     * Immutable stock movements logger (`stock_movements`).
     * Low-stock alert queries (`stockQuantity <= reorderThreshold`).
* **Your Tasks:**
  1. Review product attributes (SKU, barcode, category, unit) against your POS catalog.
  2. Test product creation and stock movements via Swagger UI.
  3. Connect Flutter's Inventory screen to fetch real products from `GET /api/v1/products`.
* **Deliverables:** Inventory catalog with moving average cost tracking and movement history.

---

### Phase 6: POS Engine, Cashier Shifts & Invoicing (NBR Tax) [COMPLETED & VERIFIED]
*Goal: High-speed POS checkout, cashier shift management, and Bahrain-compliant tax invoicing.*

* **Antigravity Tasks:**
  1. Implement `src/modules/pos/`:
     * Cashier shift management: Open shift (`opening_float`), Close shift with drawer cash reconciliation (`pos_sessions`).
     * POS checkout pipeline: `POST /api/v1/pos/checkout` with `Idempotency-Key` header.
     * Row-level locking on inventory (`SELECT FOR UPDATE`) to prevent overselling.
     * Split payments handling (Cash + Card + BenefitPay).
  2. Implement `src/modules/invoicing/`:
     * Gapless sequence generator using atomic row locks on `document_sequences` (`INV-2026-0001`).
     * Bahrain NBR compliant tax invoices (CR number, VAT number, 10% VAT itemization, date of supply).
     * Customer management (B2B CR & VAT numbers).
  3. Integration Test Suite:
     * `tests/integration/pos-invoicing.test.ts` (10 passing tests verifying atomic checkout, ledger posting, stock relief, idempotency, customer invoices, and shift drawer balancing).
* **Your Tasks:**
  1. Test POS checkout from Swagger UI (`/docs`) or via a test script with split payments.
  2. Connect Flutter's POS screen cart checkout button to `POST /api/v1/pos/checkout`.
  3. Verify that invoice numbers increment without gaps (`INV-2026-0001`, `INV-2026-0002`).
* **Deliverables:** Operational POS checkout pipeline linked atomically to inventory and accounting.

---

### Phase 7: General Ledger Reports & Owner Dashboard Analytics [COMPLETED & VERIFIED]
*Goal: Generate real-time financial statements and high-speed mobile dashboard KPIs.*

* **Antigravity Tasks:**
  1. Implement `src/modules/accounting/reports/`:
     * **Trial Balance:** Aggregated balances across all accounts verifying $\sum \text{Debits} = \sum \text{Credits}$ (`GET /api/v1/accounting/reports/trial-balance`).
     * **General Ledger:** Account-specific transaction history across custom date ranges with running balances (`GET /api/v1/accounting/reports/general-ledger`).
     * **Profit & Loss (P&L):** Revenue $-$ COGS $-$ Operating Expenses $=$ Net Profit (`GET /api/v1/accounting/reports/profit-and-loss`).
     * **Balance Sheet:** Assets $=$ Liabilities $+$ Equity (`GET /api/v1/accounting/reports/balance-sheet`).
  2. Implement `src/modules/analytics/`:
     * Owner Dashboard KPI endpoint (`GET /api/v1/analytics/owner-dashboard`): pre-aggregated Net Profit, Revenue, Cash/Bank liquidity, Top Selling Products, and payment distributions.
  3. Integration Test Suite:
     * `tests/integration/reports-analytics.test.ts` (7 passing tests verifying Trial Balance balance, General Ledger running balances, P&L formulas, Balance Sheet equality, Owner Dashboard aggregation, timeframe filtering, and RBAC security).
* **Your Tasks:**
  1. Verify the Trial Balance debits and credits match after recording test sales via Swagger UI (`/docs`).
  2. Connect Flutter's Dashboard and Accounting screens to the new reporting endpoints.
  3. Test opening the dashboard from mobile/web to verify instantaneous load time.
* **Deliverables:** Live Trial Balance, P&L, Balance Sheet, and Owner Dashboard API.

---

### Phase 8: Reliability (Outbox, Audit) & End-to-End MVP Verification [COMPLETED & VERIFIED]
*Goal: Asynchronous event processing, append-only auditing, and complete milestone validation.*

* **Antigravity Tasks:**
  1. Implement `src/core/outbox/`:
     * Transactional outbox worker polling `outbox_events` via BullMQ and batch processing (`OutboxWorker`, `OutboxService`, `OutboxDispatcher`).
     * Asynchronous receipt sending, webhook triggers, and notification decoupling.
  2. Implement `src/modules/audit/`:
     * Append-only audit logger capturing user ID, IP address, action type, entity diffs (`AuditService`, `AuditController` at `GET /api/v1/audit/logs`).
  3. Write and run End-to-End Test Suite (`tests/e2e/mvp-workflow.test.ts`):
     * Complete 9-step business journey: Register Company -> Invite Cashier -> Create Product -> Open Register Shift -> Split-Payment POS Checkout -> B2B Tax Invoice -> Outbox Event Processing -> Shift Close & Drawer Reconciliation -> Assert Trial Balance, Balance Sheet, and Owner Dashboard.
* **Your Tasks:**
  1. Run the entire test suite: `npm test` (All 57 tests passing across 8 suites).
  2. Perform full manual end-to-end test from Swagger UI (`/docs`) or Flutter client.
  3. Sign off on backend MVP completion!
* **Deliverables:** Production-ready backend with automated test suite, audit logging, and outbox reliability.

---

## 3. Backend Roadmap Status Summary: 100% Complete

All 8 foundational phases have been implemented, tested, and verified:
- [x] **Phase 0:** Environment Setup (Docker PostgreSQL 16 + Redis 7 + DB Probe)
- [x] **Phase 1:** Scaffolding & Core Infrastructure (`BHDDecimal`, TenantContext, Fastify, Swagger)
- [x] **Phase 2:** Database Design, SQL Trigger & Seeding (28 Relational Tables, Deferred Balance Trigger)
- [x] **Phase 3:** Auth, JIT Expiring Access & Discord RBAC (Registration, JWT, MFA, Expiring Invites)
- [x] **Phase 4:** Central Transaction Engine & Accounting Core (Versioned Rules, Immutable Reversals)
- [x] **Phase 5:** Inventory Engine & AVCO Valuation (Instant Barcodes, AVCO Recalculation, Movements)
- [x] **Phase 6:** POS Engine, Shifts & Invoicing (Shift Sessions, Atomic Checkout, Idempotency, NBR Invoices)
- [x] **Phase 7:** General Ledger Reports & Owner Dashboard (Trial Balance, GL, P&L, Balance Sheet, Dashboard)
- [x] **Phase 8:** Reliability & End-to-End MVP Verification (BullMQ Outbox, Audit Trail, 9-Step E2E Suite)

---

## 4. V1.1 Expansion (Frontend-Backend Synchronization) [COMPLETED]

To fully power the new modules and workflows in the Flutter V1.1 redesign:
- [x] **Purchases Module (`/api/v1/purchases`):**
  - Schema: `PurchaseBill`, `PurchaseBillItem` (status: `DRAFT`, `PENDING`, `PAID`, `OVERDUE`).
  - Double-entry expense posting: Debit Expense/COGS, Debit VAT Recoverable (`2110`), Credit AP (`2010`) or Cash (`1010`)/Bank (`1020`).
  - Bill payments via `POST /purchases/:id/pay` with real-time status transitions.
- [x] **Expenses & Recurring Schedules (`/api/v1/expenses`):**
  - Schema: `ExpenseCategory`, `Expense`, `RecurringExpense`.
  - Direct operational expense logging with Cash, Bank Transfer, or Petty Cash source.
  - Automated due processing via `POST /expenses/recurring/process-due` (auto-logs expenses & advances interval).
- [x] **Finance & Accounting Expansion (`/api/v1/accounting`):**
  - Editable Journal Entries via `PATCH /journals/:id` with strict balance assertion ($\sum \text{Debit} = \sum \text{Credit}$).
  - Full revision history via `GET /journals/:id/audit-history` backed by `JournalEditAudit`.
  - Internal Liquidity Transfers via `POST /transfers` (Cash `1010` <-> Bank `1020`).
  - Account Statement & Ledger subpages via `GET /accounts/:id/ledger` with expense category sub-ledger filter.
- [x] **Inventory & Vendor Linking (`/api/v1/suppliers`, `/api/v1/inventory`):**
  - Vendor metadata (Name, Company Name, Contact Person, Phone, Email, VAT) linked to `StockMovement`.
  - Suppliers CRUD API.
- [x] **Company Settings & Invoicing (`/api/v1/auth/company`, `/api/v1/auth/me`):**
  - Company `address` and `invoiceSettings` customization (template style, logo toggle, header notes, terms, default folder).
  - User profile updates via `PATCH /api/v1/auth/me`.
