# Apex — Financial OS & POS

Multi-tenant ERP, Point of Sale (POS), and double-entry accounting platform built for businesses in Bahrain, featuring 3-decimal BHD precision (`ROUND_HALF_UP`), 10% NBR VAT compliance, and an offline-first Windows desktop client.

## Core Modules

- **Point of Sale (POS) & Shifts:** Register shift open/close, cash/card/BenefitPay & split payments, offline checkout queueing, and PDF receipts.
- **Invoicing & Receivables:** Estimates, delivery notes, tax invoices, receipt vouchers, credit notes, and customer aging/statements.
- **Purchases & Payables:** Purchase orders (PO-to-Bill conversion), supplier bills, split/partial payments, vendor credits, payment vouchers, and AP aging.
- **Expenses & Reimbursements:** Categorized direct/accrued expenses, recurring schedules, and per-person `2030` Employee / `2040` Shareholder reimbursement ledgers.
- **Inventory & Costing:** Product catalog, stock movements, and Moving Weighted Average Cost (AVCO) synced atomically with the General Ledger.
- **Accounting, Banking & Reports:** Automated journal entries, manual journals, bank reconciliation, Profit & Loss, Balance Sheet, Cash Flow, and VAT summaries.
- **Platform Admin & Access Control:** Multi-tenant provisioning, RBAC permissions, invite-code activation, TOTP MFA, and tamper-evident audit logs.

## Tech Stack & Repository Layout

| Directory | Stack | Purpose |
| :--- | :--- | :--- |
| `frontend/` | Flutter (Windows Desktop), SQLite (`sqflite_common_ffi`) | Offline-first desktop client with local SQLite cache & sync outbox |
| `backend/` | Node.js 22, TypeScript, Fastify 5, Prisma 6, PostgreSQL, Redis/BullMQ, Zod, `decimal.js` | Multi-tenant REST API, atomic ledger engine, and sync endpoints |
| `admin-panel/` | React 19, TypeScript, Vite 8, Tailwind CSS v4 | Platform admin portal for tenant provisioning & plan management |
| `website/` | HTML/CSS/JS, Node.js | Public marketing & onboarding portal |
| `docs/` | HTML, Markdown | System documentation (`docs/apex-docs.html`) & pre-launch notes |
| `installer/` | Inno Setup, Ed25519 signing scripts | Signed Windows release packaging |

## Quick Start (Local Development)

### 1. Start Test PostgreSQL & Redis (Optional Local Infra)
```powershell
docker compose -f docker-compose.test.yml up -d
```

### 2. Backend (`backend/`)
Configure `backend/.env` with your PostgreSQL `DATABASE_URL` and secrets, then run:
```powershell
cd backend
npm install
npm run prisma:generate
npm run prisma:migrate
npm run dev
```

### 3. Admin Panel (`admin-panel/`)
```powershell
cd admin-panel
npm install
npm run dev
```

### 4. Desktop Client (`frontend/`)
```powershell
cd frontend
flutter pub get
flutter run -d windows
```

## Verification & Tests

- **Backend:** `cd backend; npm run build; npm test`
- **Admin Panel:** `cd admin-panel; npm run lint; npm run build`
- **Frontend:** `cd frontend; flutter analyze; flutter test`
- **Full Release Gate:** `npm run megalodon` (from repo root)
