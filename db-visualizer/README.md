# Apex Database Visualizer & Explorer 🗺️📊

A separate, web-based visual database map and table explorer for **Apex Financial OS & POS**.

Built with **React 19**, **TypeScript**, **Tailwind CSS v4**, and **Node.js / Express**, connecting safely to Apex's live **Neon PostgreSQL** database in **100% read-only mode** with real-time change detection.

---

## 1. Purpose & Design Philosophy

The primary goal of this tool is **learning, understanding, and exploring the database architecture** of Apex, without needing prior database administration experience:
- **Beginner-Friendly**: Designed so anyone—even a complete newcomer or a 3rd grader—can look at the visual map and intuitively understand what each table stores and why tables are linked together.
- **Obsidian-Inspired Visual Map**: Interactive nodes for all 34 database tables, organized into clean domain clusters with curved relationship lines, directional arrows, and hover explanations.
- **Supabase-Inspired Table Explorer**: Full spreadsheet grid view to browse real records, sort columns, search data, click foreign keys to jump across related tables, and inspect individual rows.
- **Learning Mode & Interactive Tours**: Guided walkthroughs that trace real Apex transactions (e.g. *The Life of a POS Sale*, *Double-Entry Bookkeeping*, *Multi-Tenant Security*, *Supplier Purchasing*) step-by-step through the database schema.
- **Live Updates**: Connects to the same database as Apex, detects changes in near real-time via Server-Sent Events (SSE), and flashes live row count updates without refreshing the page.
- **100% Isolated & Safe**: Zero modifications to Apex's database schema or Flutter codebase; strictly read-only API; sensitive cryptographic fields (passwords, MFA secrets, auth tokens) are automatically masked.

---

## 2. Architecture & Data Flow

```
┌─────────────────────────────────────────────────────────────┐
│                      Apex Neon Postgres                      │
│                  (neondb - 34 tables, 64 FKs)               │
└──────────────────────────────┬──────────────────────────────┘
                               │
                DATABASE_URL   │  (Read-Only pg Pool)
                               ▼
┌─────────────────────────────────────────────────────────────┐
│          Apex DB Visualizer Server (Port 5055)              │
│                                                             │
│  • Schema Extractor: queries information_schema + metadata  │
│  • Live Change Detector: 2.5s polling loop for row updates   │
│  • Data Sanitizer: auto-masks password_hash, mfa_secret     │
│  • Endpoints:                                               │
│    - GET /api/schema          (tables, relations, domains)  │
│    - GET /api/schema/journeys (interactive learning tours)  │
│    - GET /api/tables/:t/data  (paginated spreadsheet rows)  │
│    - GET /api/tables/:t/record/:id (record + child relations)│
│    - GET /api/events          (SSE real-time stream)        │
│    - GET /api/health          (DB connectivity & latency)   │
└──────────────────────────────┬──────────────────────────────┘
                               │
               REST + SSE      │  (JSON / EventStream)
                               ▼
┌─────────────────────────────────────────────────────────────┐
│             Apex DB Visualizer Web Frontend                 │
│                                                             │
│  • Visual Database Map:                                     │
│    - Smooth Pan & Zoom (25% to 250%)                        │
│    - Draggable Table Node Cards with live record counters   │
│    - Cubic Bezier relationship lines with hover tooltips    │
│    - Force auto-arrange & Domain Clusters layout            │
│    - Interactive MiniMap & Domain legend filters            │
│  • Table Explorer:                                          │
│    - Supabase-style spreadsheet grid with sorting & search  │
│    - Clickable Foreign Key navigation chips                 │
│    - Record Inspector with related child records            │
│  • Learning Mode:                                           │
│    - Step-by-step transaction walkthroughs                  │
│    - Automatic camera pan & zoom to current step table      │
│    - Plain-English explanations & beginner glossary         │
└─────────────────────────────────────────────────────────────┘
```

---

## 3. Database Schema Overview (Discovered from Apex)

Apex's database comprises **34 tables** interconnected by **64 foreign key relationships**, classified into 6 business domains:

| Domain | Tables | Description |
|---|---|---|
| **POS & Sales** 🟢 | `sales`, `sale_lines`, `sale_payments`, `pos_sessions`, `invoices`, `invoice_lines` | Cash register operations, till shifts, customer receipts, and B2B invoices |
| **Accounting & Finance** 🔵 | `accounts`, `journal_entries`, `journal_lines`, `journal_edit_audits`, `document_sequences` | Bahrain standard Chart of Accounts, balanced double-entry ledger vouchers, audit trails |
| **Inventory & Catalog** 🟡 | `products`, `product_categories`, `stock_movements`, `suppliers`, `customers` | Product SKUs, barcodes, immutable inventory ledger, and client profiles |
| **Purchasing & Expenses** 🔴 | `purchase_bills`, `purchase_bill_items`, `expenses`, `expense_categories`, `recurring_expenses` | Wholesaler vendor invoices, operational overhead costs, recurring subscriptions |
| **Identity & Access** 🟣 | `companies`, `users`, `company_memberships`, `roles`, `permissions`, `role_permissions`, `membership_roles`, `invitations` | Multi-tenant tenant boundaries, user accounts, RBAC roles, and granular security permissions |
| **Audit & System** ⚪ | `audit_logs`, `outbox_events`, `idempotency_records`, `platform_admins`, `app_releases` | Tamper-proof audit flight recorder, offline sync outbox, duplicate billing protection |

---

## 4. How to Run

### Prerequisites
- Node.js v20+ (tested on Node.js v24)
- Apex `backend/.env.local` or `backend/.env` containing `DATABASE_URL` (automatically discovered)

### Starting the Visualizer

From the repository root or the `db-visualizer` folder:

```bash
cd db-visualizer

# 1. Install dependencies
npm install

# 2. Build the web application
npm run build

# 3. Start the visualizer server (serves both web UI and API)
npm start
```

Open your browser and navigate to:
👉 **`http://localhost:5055`**

### Development Mode (with Hot-Reloading)

```bash
cd db-visualizer
npm run dev
```
- Server runs on `http://localhost:5055`
- Vite frontend runs with hot reloading on `http://localhost:5180` (proxying `/api` to 5055)

---

## 5. Security & Safety Controls

Following the **Apex Engineering & Security Standards (`AGENTS.md`)**:
- **Read-Only API**: All API routes only execute `SELECT` queries. There are zero mutation endpoints (`POST`, `PUT`, `DELETE` for records do not exist).
- **SQL Injection Prevention**: All table data endpoints sanitize input against known schema columns and use parameterized queries (`$1, $2, ...`).
- **Cryptographic Credential Masking**: Any column matching `password`, `secret`, `token`, `hash`, or `mfa_secret` is automatically replaced with `•••••••• (Masked for Security)` before sending to the browser.
- **Tenant Isolation**: Schema inspection runs within PostgreSQL's public schema, and table explorer supports filtering by `company_id`.
