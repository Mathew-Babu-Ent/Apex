# APEX — Web Testing Prototype (Vercel & Local)

> **Integrated Business Management, POS & Financial OS Prototype**  
> Bahrain Localization (BHD, 3-decimal precision, 10% VAT, NBR compliance)

This folder (`web-testing`) contains a standalone, integrated, fully working prototype of Apex configured for **Vercel** serverless hosting and self-service testing. It features the authentic production Flutter Web UI and Fastify TypeScript backend with zero errors.

---

## 🚀 Quick Start (Local Testing)

### 1. Run the Integrated Prototype
From the `web-testing` directory:
```bash
npm run dev
```
Open your browser to:
- **Application Web UI:** [http://localhost:3000](http://localhost:3000) (Serves the complete production Flutter Web interface)
- **Interactive Swagger Docs:** [http://localhost:3000/docs](http://localhost:3000/docs)
- **Healthcheck & DB Status:** [http://localhost:3000/health](http://localhost:3000/health)

---

## ☁️ Vercel Deployment Guide

This package is optimized for Vercel out of the box with `vercel.json`, `/api` serverless handlers, and pre-compiled `/public` web assets.

### Deploying via Vercel CLI
```bash
# 1. Install Vercel CLI (if not already installed)
npm i -g vercel

# 2. Deploy from the web-testing folder
cd web-testing
vercel deploy --prod
```

### Environment Variables on Vercel (Optional)
- `DATABASE_URL`: Connection string to PostgreSQL (e.g. Neon, Supabase). If omitted, the prototype operates with graceful fallback.
- `JWT_SECRET`: Secret key for JWT issuance (e.g. `apex_prod_secret_2026`).

---

## 🧪 Automated Test Verification

Execute the complete 3-tier automated test suite:

```bash
# Run all tests (Frontend + Backend + Integration)
npm test

# Run backend accounting & rule tests
npm run test:backend

# Run frontend Flutter widget & responsive overflow tests
npm run test:frontend

# Run integration tests for the 6 core business scenarios
npm run test:integration
```

---

## 📋 Tester Walkthrough Guide: 6 Core Business Scenarios

Testers can verify each of the 6 core business scenarios directly through the production user interface:

### 1. "I sold an item but wasn't paid then. He'll pay later"
* **Where to test:** Navigate to **Invoices** in the sidebar $\rightarrow$ click **Create Invoice**.
* **Steps:**
  1. Select a customer (e.g. *Ebrahim Al-Saeed*).
  2. Set Payment Terms to **Net 30** (Due Date in 30 days).
  3. Add line item: 10 units at `20.000 BHD` (Subtotal `200.000 BHD`, 10% VAT `20.000 BHD`, Total `220.000 BHD`).
  4. Click **Issue Invoice**.
* **What to verify:**
  - Invoice status displays as **Issued / Unpaid** with `Amount Paid = 0.000 BHD` and `Balance Due = 220.000 BHD`.
  - In **Financial Overview / Chart of Accounts**: Accounts Receivable (Account 1200) increases by `220.000 BHD`, Sales Revenue (4010) records `200.000 BHD`, and VAT Output Tax (2100) records `20.000 BHD`.

---

### 2. "I sold an item and was paid immediately"
* **Where to test:** Navigate to **POS** in the sidebar.
* **Steps:**
  1. Select products from the catalog to add to the cart (e.g. 2 units of *Specialty Coffee Beans*).
  2. In the right-hand Current Sale panel, verify subtotal, 10% VAT, and total.
  3. Select **Cash** as the payment method.
  4. Click **Complete Sale & Print Receipt**.
* **What to verify:**
  - Receipt dialog opens immediately with consecutive receipt number (e.g. `REC-2026-0001`).
  - Cash on Hand (Account 1010) increases by the total amount.
  - In **Inventory**: Item stock is reduced by 2 units, and Cost of Goods Sold (5010) is posted at AVCO cost.

---

### 3. "I sold an item and the amount of cash was paid partially"
* **Where to test:** Navigate to **Invoices** in the sidebar.
* **Steps:**
  1. Click on an existing issued invoice (or create a new invoice for `110.000 BHD`).
  2. Click **Edit Invoice / Record Payment**.
  3. Enter `40.000 BHD` as the payment received and set status to **Partially Paid**.
  4. Save changes.
* **What to verify:**
  - Invoice status updates to **Partially Paid**.
  - `Amount Paid` displays `40.000 BHD` and `Balance Due` automatically recalculates to `70.000 BHD`.
  - Cash on Hand (1010) increases by `40.000 BHD`, and Accounts Receivable (1200) retains the remaining `70.000 BHD`.

---

### 4. "I bought some inventory but didn't pay then, will pay later"
* **Where to test:** Navigate to **Purchases** in the sidebar $\rightarrow$ click **Record Purchase Bill**.
* **Steps:**
  1. Select a vendor/supplier (e.g. *Gulf Packaging & Cartons*).
  2. Set **Payment Source** to **Credit / Trade Payable**.
  3. Add items: 50 units of packaging materials at `4.000 BHD` unit cost.
  4. Set Due Date to 30 days ahead.
  5. Click **Record Bill**.
* **What to verify:**
  - Purchase bill status displays as **Pending / Unpaid** with `Paid = 0.000 BHD` and `Due = 220.000 BHD`.
  - In **Inventory**: Product stock quantity increases by 50 units and Moving Weighted Average Cost (AVCO) is recalculated.
  - In **Finance**: Accounts Payable (Account 2010) increases by `220.000 BHD` (liability), Inventory (1300) debited `200.000 BHD`, and Recoverable Input VAT (2110) debited `20.000 BHD`.

---

### 5. "I bought some inventory and paid them immediately"
* **Where to test:** Navigate to **Purchases** in the sidebar $\rightarrow$ click **Record Purchase Bill**.
* **Steps:**
  1. Select a vendor/supplier.
  2. Set **Payment Source** to **Cash** or **Bank**.
  3. Add items: 30 units at `5.000 BHD` each (`150.000 BHD` subtotal, `15.000 BHD` VAT, `165.000 BHD` total).
  4. Click **Record Bill**.
* **What to verify:**
  - Purchase bill status displays as **Paid** with `Balance Due = 0.000 BHD`.
  - Cash on Hand (1010) or Bank Account (1020) decreases by `165.000 BHD`.
  - Inventory quantity increases by 30 units with AVCO recalculated.

---

### 6. "I bought some inventory and I paid partial amount only"
* **Where to test:** Navigate to **Purchases** in the sidebar.
* **Steps:**
  1. Locate the credit bill created in Scenario 4 (Total `220.000 BHD`, Pending).
  2. Click the bill row $\rightarrow$ click **Record Payment / Edit Bill**.
  3. Enter `80.000 BHD` cash disbursement against the bill.
  4. Save payment.
* **What to verify:**
  - Bill status reflects partial settlement with `Paid Amount = 80.000 BHD` and `Outstanding Balance = 140.000 BHD`.
  - In **General Ledger**: Accounts Payable (2010) is debited `80.000 BHD` (reducing liability) and Cash on Hand (1010) is credited `80.000 BHD` (asset outflow).
  - The remaining `140.000 BHD` liability is accurately tracked in the balance sheet.

---

## 🏛️ Financial Precision & Audit Integrity

- **3-Decimal BHD Currency:** All calculations use strict Banker's Rounding without IEEE 754 floating-point inaccuracies.
- **Double-Entry Equilibrium:** Every transaction generates equal and balanced debits and credits ($\sum \text{Debit} = \sum \text{Credit}$).
- **NBR 10% VAT Compliance:** Automated segregation between 10% Output VAT Payable (Account 2100) and 10% Recoverable Input VAT (Account 2110).
- **AVCO Inventory Valuation:** Real-time recalculation using moving weighted average formula on every receipt.
