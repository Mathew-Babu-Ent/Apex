# Apex Platform HQ — Software Owner Admin Panel

An executive-grade, production-ready SaaS administration portal designed specifically for the **Software Owner / Platform Operator** of **Apex Financial OS & POS**.

Built with **React 19**, **TypeScript**, **Vite**, **Tailwind CSS v4**, and **Lucide Icons**, tailored for the GCC / Bahrain SaaS market (Bahraini Dinar `BHD` with strict 3-decimal precision, Commercial Registration `CR#`, and National Bureau for Revenue `NBR` 10% VAT tax compliance).

---

## 🌟 Executive Overview & Key Pillars

| Pillar | Software Owner Capability |
| :--- | :--- |
| **📈 Executive Dashboard** | Real-time Monthly Recurring Revenue (**MRR**), Annual Run Rate (**ARR**), Average Revenue Per User (**ARPU**), Customer Lifetime Value (**LTV**), and total retail transaction volume processed across all customer POS devices. |
| **💳 Customer Subscriptions** | Full subscription lifecycle management: live plan upgrades/downgrades, trial extensions (+7, +14, +30 days), auto-renew toggles, suspension, and churn mitigation. |
| **🏢 Tenant Organization Directory** | Complete customer business catalog (CR#, VAT#, owner contacts, outlets, POS registers, and live resource quotas). Includes single-click support impersonation diagnostic tokens. |
| **🎛️ Feature Flags & Module Quotas** | Dynamic per-tenant entitlements: toggle AVCO inventory valuation, NBR tax invoicing, WhatsApp receipt outbox, General Ledger reports, multi-branch, and external API webhooks. |
| **🏷️ Plans & Pricing Engine** | Configure SaaS tiers (**Starter**, **Professional**, **Enterprise**, **Custom**), monthly/annual pricing with automatic discounts, and usage limits. |
| **🧾 SaaS Billing & B2B Tax Invoicing** | Bahrain E-Invoicing compliant platform invoices billed to customer companies with 10% VAT breakdowns, printable tax invoices, and payment tracking (BenefitPay, Bank Wire, Credit Card). |
| **🎟️ Promotional Coupons & Subsidies** | Manage acquisition discounts, launch promos (e.g. `BAHRAIN2026`), and Tamkeen startup subsidies. |
| **⚡ Platform Telemetry & Infrastructure** | Live health probe of Fastify REST API, PostgreSQL 16 database latency, BullMQ outbox event queues, and Redis session stores. |
| **📢 Broadcast Announcements** | Publish global alert banners pushed instantly to all connected customer store POS terminals and dashboards. |
| **🛡️ Super Admin Audit Trail** | Append-only security audit log recording every administrative action, timestamp, admin email, IP address, and payload diff with CSV export. |

---

## 🏗️ Architecture & Backend Integration

The Admin Panel is configured by default to connect directly to the **Live Fastify Backend**:

1. **Direct Fastify Backend API Connection (`http://localhost:3000/api/v1/admin`):**
   - Automatically synchronizes with the PostgreSQL database.
   - Live endpoints for tenant directory (`GET /api/v1/admin/tenants`), platform overview KPIs (`GET /api/v1/admin/overview`), and tenant status controls (`PATCH /api/v1/admin/tenants/:id/status`).
   - Clean slate: demo data can be wiped at any time directly from the Admin Panel or via the backend CLI.
2. **Offline Fallback / Standalone Mode:**
   - If the backend server is stopped, the panel gracefully falls back to local state so the interface remains fully operational.

### 🧹 Purging Demo Data

To purge all dummy demo companies (`Apex Retail W.L.L.`), sample users, and mock sales:
- **From the Admin UI:** Navigate to **Settings** $\rightarrow$ Click **"Purge Backend Demo Data"** in the Danger Zone.
- **From the Backend CLI:** Run `npm run prisma:clean` inside `backend/`.

---

## 📁 Folder Structure

```
Apex/admin-panel/
├── index.html                   # HTML Entrypoint with SEO & Favicon
├── package.json                 # Dependencies (React, Lucide, Tailwind v4)
├── tsconfig.json                # TypeScript Root Configuration
├── tsconfig.app.json            # Strict Frontend Bundler Config
├── vite.config.ts               # Vite + Tailwind v4 Plugin Setup
├── src/
│   ├── index.css                # Tailwind CSS v4 & custom scrollbars
│   ├── main.tsx                 # React DOM Root
│   ├── App.tsx                  # Master View Switcher & Layout
│   ├── types/
│   │   ├── tenant.ts            # Customer Tenant & Quota types
│   │   ├── subscription.ts      # Plan & Subscription schemas
│   │   ├── invoice.ts           # SaaS Billing Invoice types
│   │   ├── coupon.ts            # Promo coupon definitions
│   │   ├── system.ts            # System Health & Broadcast models
│   │   └── analytics.ts         # MRR, ARR, and Trend telemetry
│   ├── data/
│   │   ├── mockTenants.ts       # Seeded Bahrain customer companies
│   │   ├── mockPlans.ts         # Starter, Pro, Enterprise packages
│   │   ├── mockInvoices.ts      # Bahrain B2B Tax Invoices
│   │   ├── mockCoupons.ts       # Promotional voucher codes
│   │   ├── mockSystem.ts        # Cluster telemetry & audit seeds
│   │   └── mockAnalytics.ts     # 6-Month MRR historical trends
│   ├── services/
│   │   ├── storageService.ts    # Reactive LocalStorage manager
│   │   └── apiService.ts        # Fastify Backend API Bridge
│   ├── context/
│   │   └── AdminContext.tsx     # Centralized State & Action Dispatcher
│   ├── components/
│   │   ├── layout/
│   │   │   ├── Sidebar.tsx      # Navigation with active notification badges
│   │   │   ├── Header.tsx       # Mode switcher, live probe, quick actions
│   │   │   └── NotificationToast.tsx # Toast notification system
│   │   ├── dashboard/
│   │   │   ├── MetricCard.tsx   # SaaS KPI Cards (MRR, ARR, ARPU)
│   │   │   ├── RevenueChart.tsx # Interactive SVG 6-Month MRR trajectory
│   │   │   ├── PlanDistributionChart.tsx # Tier revenue breakdown
│   │   │   ├── RecentActivitiesList.tsx  # Real-time event feed
│   │   │   └── DashboardView.tsx         # Consolidated Executive View
│   │   ├── subscriptions/
│   │   │   ├── SubscriptionsView.tsx     # Filterable subscriptions table
│   │   │   ├── ChangePlanModal.tsx       # Interactive Plan Changer
│   │   │   └── ExtendTrialModal.tsx      # Trial Extension Dialog
│   │   ├── tenants/
│   │   │   ├── TenantsView.tsx           # Customer Business Directory
│   │   │   ├── TenantDetailDrawer.tsx    # Slide-over customer profile & telemetry
│   │   │   └── AddTenantModal.tsx        # Customer Onboarding Wizard
│   │   ├── plans/
│   │   │   ├── PlansView.tsx             # Interactive pricing matrix
│   │   │   └── EditPlanModal.tsx         # Tier & Quota Editor
│   │   ├── billing/
│   │   │   ├── BillingInvoicesView.tsx   # Invoices & Receivables table
│   │   │   ├── InvoiceDetailModal.tsx    # Bahrain B2B Tax Invoice view
│   │   │   └── RecordPaymentModal.tsx    # Settlement dialog (BenefitPay/Wire)
│   │   ├── coupons/
│   │   │   ├── CouponsView.tsx           # Voucher management
│   │   │   └── CreateCouponModal.tsx     # Voucher creation form
│   │   ├── system/
│   │   │   ├── SystemHealthView.tsx      # Fastify, Postgres, BullMQ cluster
│   │   │   └── BroadcastBannerModal.tsx  # Global merchant announcement
│   │   ├── audit/
│   │   │   └── AuditLogsView.tsx         # Security audit log & CSV export
│   │   └── settings/
│   │       └── SettingsView.tsx          # Legal tax identity & API config
│   └── utils/
│       └── formatters.ts        # BHD 3-decimal currency & date formatters
```

---

## 🚀 Getting Started

### 1. Development Server

From the workspace root:

```bash
cd admin-panel
npm run dev
```

Visit **`http://localhost:5174`** in your browser.

### 2. Production Build & Verification

```bash
cd admin-panel
npm run build
```

Builds into optimized, zero-error distribution assets in `admin-panel/dist/`.

---

## 🔗 Fastify Backend Integration

The backend in `backend/` includes dedicated SaaS Super Admin routes under `/api/v1/admin`:
- `GET /api/v1/admin/overview`: Consolidated SaaS platform stats (total tenants, sales count, gross retail volume, estimated MRR).
- `GET /api/v1/admin/tenants`: Direct query of PostgreSQL `companies` table with user and sales counts.
- `PATCH /api/v1/admin/tenants/:id/status`: Suspend or activate customer companies.
- Interactive Swagger documentation available at `http://localhost:3000/docs` under the **SaaS Super Admin** tag.
