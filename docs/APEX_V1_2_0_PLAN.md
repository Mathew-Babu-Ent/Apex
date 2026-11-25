# Implementation Plan — Apex V1.2.0: Commercial Accounting & Document Suite

## 1. Executive Summary & Problem Statement

In business accounting, **not all transactions are invoices, and not all outgoing commitments are bills**. Treating them as generic bills or invoices creates severe accounting distortion:
- **General Ledger Corruption:** Posting non-binding quotes or delivery slips directly into the GL inflates revenue, expenses, and tax liabilities prematurely.
- **NBR Tax Audit Exposure:** In the Kingdom of Bahrain, reducing a customer's balance or canceling an invoice after delivery requires a formal **Tax Credit Note** referencing the original Tax Invoice TRN and supply date. Deleting or modifying posted invoices violates NBR audit standards.
- **Broken Operational Tracking:** Warehouses need **Delivery Notes** without pricing, procurement needs **Purchase Orders** without immediate liability, and cashiers need **Vouchers** proving cash movements.
- **Item Detail Blindspots:** High-value goods (such as laptops, electronics, machinery, and vehicles) cannot be invoiced with just a title like *"HP Victus Laptop"*. Customers and auditors require full technical specifications (RAM, CPU, Display, GPU, Battery, Storage, Serial Numbers) printed on the invoice and stored in the catalog.

**Apex V1.2.0** elevates Apex from a transactional POS & Invoicing tool into a **complete commercial double-entry ERP suite**, formalizing all 5 financial document families and rich item master specifications across the backend, frontend, local-first engine, and report generators.

---

## 2. Document Taxonomy & General Ledger Impact

```mermaid
flowchart TD
    subgraph NonPosting ["Non-Posting Operational Documents (No GL Impact)"]
        EST["Estimate / Quotation (EST-XXXX)"]
        PO["Purchase Order (PO-XXXX)"]
        DN["Delivery Note (DN-XXXX)"]
        REC_AUDIT["Bank Reconciliation Matching"]
    end

    subgraph PostingSales ["Posting Sales Documents (Mutates GL & Tax)"]
        INV["Tax Sales Invoice (INV-XXXX)<br>Dr AR 1200 / Cr Rev 4010 / Cr VAT 2100"]
        POS["Sales Receipt (REC-XXXX)<br>Dr Cash 1010 / Cr Rev 4010 / Cr VAT 2100"]
        CN["Tax Credit Note (CN-XXXX)<br>Dr Rev 4010 / Dr VAT 2100 / Cr AR 1200"]
        CRF["Customer Refund<br>Dr Rev / Dr VAT / Cr Bank 1020"]
    end

    subgraph PostingPurchases ["Posting Purchase Documents (Mutates GL & Tax)"]
        BILL["Purchase Bill (BILL-XXXX)<br>Dr Expense 6xxx / Dr VAT 2110 / Cr AP 2010"]
        VC["Vendor Credit (VC-XXXX)<br>Dr AP 2010 / Cr Expense 6xxx / Cr VAT 2110"]
        GRN["Purchase Receipt / GRN<br>AVCO Inventory Update & Stock Inflow"]
    end

    subgraph MoneyMovement ["Money Movement & Vouchers (Cash Flow)"]
        RV["Receipt Voucher (RV-XXXX)<br>Dr Cash/Bank / Cr AR 1200"]
        PV["Payment Voucher (PV-XXXX)<br>Dr AP 2010 / Cr Cash/Bank"]
        TRF["Liquidity Transfer<br>Dr Target / Cr Source (1010/1020/1030)"]
        EXP["Operational Expense<br>Dr Expense 6xxx / Cr Cash/Bank"]
    end

    EST -->|"Customer Approves"| INV
    INV -->|"Fulfillment"| DN
    INV -->|"Customer Overbilled/Returns"| CN
    
    PO -->|"Supplier Dispatches"| GRN
    GRN -->|"Supplier Bills"| BILL
    BILL -->|"Damaged Goods / Discount"| VC
```

---

## 3. Detailed Document Matrix & Item Specifications

### Family 1: Sales Documents (Receivables & Revenue)
1. **Sales Invoice (`INV-YYYY-XXXX`) [Live & Enhanced]**: Formal tax invoice for credit or B2B sales. Posts to GL (`Dr 1200 AR`, `Cr 4010 Sales Revenue`, `Cr 2100 VAT Output`). Enhanced with smart payment terms, PO order numbers, invoice subjects, and tax toggles.
2. **Sales Receipt (`REC-YYYYMMDD-XXXX`) [Live]**: Immediate POS cash/card sale. Relieves inventory (`Dr 5010 COGS`, `Cr 1300 Inventory`), posts revenue & VAT immediately. Triggers thermal printing and cash drawer kick.
3. **Credit Note (`CN-YYYY-XXXX`) [New in V1.2.0]**: Formal legal document reducing an issued tax invoice. Posts reversal entry (`Dr 4010 Sales Revenue`, `Dr 2100 VAT Output`, `Cr 1200 AR`), optionally returns restocked items to inventory, and references the original Invoice Number and TRN.
4. **Customer Refund [Live]**: Disburses cash or bank funds back to a customer for overpayment or return.
5. **Estimate / Quotation (`EST-YYYY-XXXX`) [New in V1.2.0]**: Commercial price proposal. Non-posting (zero GL impact). Carries validity date, terms, and a 1-click `Convert to Invoice` action.
6. **Delivery Note (`DN-YYYY-XXXX`) [New in V1.2.0]**: Accompanies physical goods delivery. Shows quantities and SKU descriptions without showing sensitive accounting prices or terms.

### Family 2: Purchase Documents (Payables & Procurement)
1. **Purchase Bill (`BILL-YYYY-XXXX`) [Live]**: Accounts Payable liability. Posts to GL (`Dr 1300 Inventory / 6xxx Expenses`, `Dr 2110 VAT Input`, `Cr 2010 AP`).
2. **Purchase Order (`PO-YYYY-XXXX`) [New in V1.2.0]**: Purchase commitment sent to supplier. Non-posting. Tracks status: `DRAFT`, `SENT`, `PARTIALLY_RECEIVED`, `FULFILLED`, `CANCELLED`. Converts into Purchase Receipt or Purchase Bill.
3. **Vendor Credit (`VC-YYYY-XXXX`) [New in V1.2.0]**: Credit note received from supplier. Reduces payable balance (`Dr 2010 AP`, `Cr 1300/6xxx Expense`, `Cr 2110 VAT Input`). Can be applied against open bills or refunded.
4. **Supplier Refund [Live]**: Records cash/bank inflow when a supplier repays an overpayment.
5. **Purchase Receipt / GRN (`GRN-YYYY-XXXX`) [Enhanced in V1.2.0]**: Goods Received Note verifying physical warehouse intake. Recalculates Weighted Average Cost (AVCO) and logs stock movements.

### Family 3: Money Movement Documents (Cash & Liquidity)
1. **Receipt Voucher (`RV-YYYY-XXXX`) [New in V1.2.0]**: Documents incoming cash/cheque/benefit payments against customer accounts. Posts `Dr 1010/1020`, `Cr 1200 AR`.
2. **Payment Voucher (`PV-YYYY-XXXX`) [New in V1.2.0]**: Documents outgoing payments discharging supplier bills or miscellaneous disbursements. Posts `Dr 2010 AP`, `Cr 1010/1020`.
3. **Liquidity Transfer [Live]**: Moves funds between internal accounts (`1010 Cash`, `1020 Bank`, `1030 Petty Cash`).
4. **Operational Expense [Live]**: Categorized business overheads with recurring schedules and receipt scanning.
5. **Deposits & Withdrawals [Live]**: Inflows from Owner Capital (3010) and outflows for Owner Drawings (3020).

### Family 4: Accounting Documents (Ledger Controls)
1. **Journal Entry [Live]**: Manual multi-line double entry with strict balanced validation (`Debit == Credit`).
2. **Debit & Credit Adjustments [Live]**: Balance corrections via adjusting journal entries.
3. **Opening Balances [Live]**: Sets up historical starting balances during initial company onboarding.
4. **Bank Reconciliation [New in V1.2.0]**: Interactive ledger reconciliation screen. Imports bank statements (CSV/OFX), reconciles against Bank GL (1020) entries, and highlights uncleared transactions.

### Family 5: Tax & Supporting Documents (Compliance)
1. **Tax Invoice [Live]**: Bahrain NBR-compliant tax invoice with QR code verification.
2. **Tax Credit Note [New in V1.2.0]**: Statutory document required when reducing a previously submitted NBR tax invoice.
3. **Payment & Receipt Vouchers [New in V1.2.0]**: Standardized PDF formats with authorized signature lines and payment method details.
4. **Statement of Account (SOA) [Live]**: Full chronological ledger breakdown for customers and suppliers with PDF/Excel export.

---

## 4. Item Specifications & Master Catalog Subsystem

### A. The Core Problem
In retail and B2B commerce (computers, mobile devices, machinery, spare parts), item titles alone (e.g. *"HP Victus 16"*) are insufficient. Commercial transactions require immutable technical specifications:
- **Processor / CPU:** e.g. Intel Core i7-13700H / AMD Ryzen 7 7840HS
- **RAM & Memory:** e.g. 16GB DDR5 5200MHz
- **Storage:** e.g. 1TB NVMe PCIe 4.0 SSD
- **Display & Graphics:** e.g. 16.1" FHD 144Hz IPS, NVIDIA RTX 4060 8GB
- **Battery & Power:** e.g. 70Wh Li-ion polymer, 230W Smart Adapter
- **Serial Numbers / IMEI / Asset Tags:** Unique instance tracking per unit sold.

### B. Two-Tier Data Architecture

```mermaid
flowchart LR
    subgraph MasterCatalog ["1. Inventory Product Master"]
        PM["Product Master Record\n• name: 'HP Victus 16 Laptop'\n• sku: 'LAP-HP-001'\n• description / specifications: Full Technical Specs"]
    end

    subgraph InvoiceEditor ["2. Invoice Line Selector"]
        PICK["Select 'HP Victus 16'"]
        AUTO["Auto-Populates Line Specs Tray"]
        EDIT["User can customize specs or append S/N on this invoice"]
    end

    subgraph Output ["3. Final Documents"]
        PDF["Tax Invoice PDF\n• Bold Title\n• Micro-specs list underneath"]
        RECEIPT["Thermal Receipt (Summary)"]
    end

    PM --> PICK
    PICK --> AUTO
    AUTO --> EDIT
    EDIT --> PDF
    EDIT --> RECEIPT
```

1. **Inventory Master Record (`Product.description` / `specifications`):**
   - Configured once in Inventory during product creation.
   - Retains the default manufacturer spec sheet.
2. **Transactional Line Item (`InvoiceLine.description` & `specifications`):**
   - Auto-populates the specs upon selecting the product.
   - Remains **fully editable** for that specific invoice without mutating the master product record (e.g. adding `S/N: 5CD34907KL`, `Warranty: 2 Years Local`, or custom RAM upgrades).
3. **Printed Document Rendering:**
   - PDF renders the item name boldly, followed by indented, elegant secondary text for the specs.
   - Eliminates customer returns, warranty fraud, and specification disputes.

---

## 5. UI/UX Design System: Zoho Books Inspiration vs. Apex Differentiation

To ensure Apex remains distinct, premium, and purpose-built for high-speed desktop operations, we deliberately separate **functional business capabilities** from **UI/UX visual styling**.

### 5.1 Invoice Creation Form: Ergonomic Capabilities vs. Apex Identity

```mermaid
flowchart TD
    subgraph Inspiration ["Functional Ergonomics Adopted from Zoho Books"]
        F1["Payment Terms (Due on Receipt, Net 15/30/60) + Auto Due Date"]
        F2["Two-tier Item Architecture (Product Title + Technical Specs)"]
        F3["Separate Customer Notes vs. Legal Terms & Conditions"]
        F4["Order Number (PO Reference) & Invoice Subject Line"]
        F5["Dual-mode Line Discounts (% or Fixed BHD)"]
        F6["Tax Inclusive vs. Tax Exclusive pricing toggle"]
    end

    subgraph ApexDesign ["Apex Proprietary UI/UX Design (Not a Copycat)"]
        D1["Native Desktop Speed: 0ms Flutter desktop runtime vs. slow Web DOM"]
        D2["Compact Spec Tray: Sleek micro-chips with slide-out tray vs. giant ugly textareas"]
        D3["Ambient Hardware Listener: Zero-click instant barcode scanning vs. 'Scan Item' modal"]
        D4["Keyboard-First Hotkeys: Enter/Tab line navigation, Ctrl+N new row, Ctrl+Enter save"]
        D5["Linear / Apple-Grade Visuals: Deep Navy & Royal Blue (#1D4ED8), 1px crisp borders, glassmorphic accents"]
    end

    Inspiration -.->|"Implemented through"| ApexDesign
```

#### Form Creation Interaction Contrast

| Area | Zoho Books Web Design | Apex Native Desktop Design |
|---|---|---|
| **Form Factor** | Sprawling web form with large white spaces, slow web transitions, and tiny inputs. | **Compact Industrial ERP Tray:** High visual density, tight vertical rhythm, 60–120 FPS native Flutter desktop rendering. |
| **Line Item Specs** | Clutters the table row with a tall, clumsy textarea that pushes table rows far apart. | **Collapsible Spec Drawer & Micro-Chips:** Compact single-line row by default showing a preview chip (`16GB RAM • RTX 4060...`). Clicking or pressing `Ctrl+E` slides out an inline spec tray. |
| **Barcode Scanning** | User must click a `[Scan Item]` button to launch a web popup or camera prompt. | **Ambient Hardware Listener:** Always-on keyboard wedge listener. Scanning a barcode with a physical scanner instantly inserts the line item in 0ms without clicking anything. |
| **Payment Terms** | Standard web `<select>` dropdown. | **Sleek Cupertino/M3 Segmented Pills:** Quick-tap tabs for `Receipt`, `Net 15`, `Net 30`, `Net 60` with animated slide transition. |
| **Pricing & Totals** | Static server-calculated text blocks. | **Live Reactive BHD KPI Badges:** Decimal.js calculating in real-time on every keystroke with color-coded tax and margin chips. |
| **Theme & Aesthetic** | Flat SaaS blue and gray. | **Apex Modern Aesthetic:** Royal Blue (`#1D4ED8`), deep slate headers, emerald success badges, and subtle 1px container borders matching our POS and Financial Dashboard. |

---

### 5.2 View Invoices Architecture: Full-Page View Switch (Linear & Stripe Pro Style)

#### A. In-Depth Teardown: What Zoho Books Does vs. Why Its Layout Falls Short

From the live inspection of Zoho Books' view invoice workflow (shown across the screenshots):

| Zoho Books Feature | How Zoho Implements It | Why Zoho's UX Suffers | How Apex V1.2.0 Solves It (The Superior Pattern) |
|---|---|---|---|
| **Layout Structure** | Outlook/Email split view (narrow left list, right detail pane). | **Squashed Data:** The left panel squashes the invoice list into a narrow, noisy column, making it impossible to see POs, customer notes, or multiline dates without awkward truncation. | **Full-Page View Switch (Option 1):** Default view is 100% full-width uncompromised ledger table. Clicking a row transitions cleanly into a dedicated full-screen Hub. |
| **Payments Received** | Collapsible table banner pinned above the invoice document. | Pushes the actual invoice document down below the fold, forcing unnecessary scrolling. | **Integrated Financial Rail (Right 35%):** Sits neatly at eye level in the right rail alongside the A4 invoice preview without displacing the document. |
| **General Ledger Journal** | Table placed at the bottom of the page showing Account, Debit, Credit. | **Burying Critical Data:** General ledger postings are buried 2,000 pixels down at the very bottom beneath the A4 document, requiring deep vertical scrolling. | **Instant Ledger Impact Card:** Displayed prominently in the Right Rail (or hotkey tab), showing exact double-entry balance (`Dr 1200 AR`, `Cr 2100 VAT`, `Cr 4010 Sales`) in 0ms without scrolling. |
| **Document Actions Menu (`...`)** | Dropdown with: `Make Recurring`, `Create Credit Note`, `Create Debit Note`, `Clone`, `View Journal`, `Delete`, `Lock Invoice`, `Invoice Preferences`. | Web dropdown requiring multiple clicks; disconnected from keyboard shortcuts. | **Apex Action Bar + Hotkeys:** High-frequency actions (`Edit`, `PDF`, `Print`, `Credit Note`) given direct buttons; extended actions (`Make Recurring`, `Clone`, `Lock Invoice`, `Preferences`) in clean desktop popover with keyboard hotkeys (`Ctrl+P` Print, `Ctrl+D` Duplicate/Clone, `Ctrl+L` Lock). |
| **Document Stamp** | Green diagonal "Paid" ribbon on the top-left of the invoice document. | Standard CSS banner overlay. | **Dynamic Status Ribbon & Stamp:** Native vector ribbons (`PAID` in emerald, `OVERDUE` in ruby, `PARTIAL` in amber, `DRAFT` in slate) rendered directly on Flutter canvas. |

---

#### B. The Click Transition: Dedicated Full-Screen Invoice Hub
When a user clicks any invoice row (or presses `Enter` on a focused row), Apex does **not** open a cramped modal or split the table into a noisy left column. Instead, the view cleanly **switches state** (`_selectedInvoice != null`) into a dedicated, full-width Invoice Hub:

```
========================================================================================
[ ← Back to Invoices ]      INV-2026-0001   [ PAID ]          [ < Prev ] [ Next > ] [ ⚙️ ]
========================================================================================
┌───────────────────────────────────────────────┐ ┌────────────────────────────────────┐
│              TAX INVOICE PREVIEW (65%)        │ │   FINANCIAL & ACTION RAIL (35%)    │
│                                               │ ├────────────────────────────────────┤
│  Apex Commercial Ltd.            TAX INVOICE  │ │ QUICK ACTIONS                      │
│  TRN: 200001234500002        # INV-2026-0001  │ │ [ ✏️ Edit ]   [ 📄 PDF ]   [ 🖨️ Print ]│
│                                               │ │ [ ↩️ Issue Credit Note ]            │
│  Bill To: Zoul Inc            Date: 25 Nov 26 │ ├────────────────────────────────────┤
│  PO: PO-ZOUL-994              Terms: Due Rcpt │ │ PAYMENTS RECEIVED (1)              │
│ ───────────────────────────────────────────── │ │ • 25 Nov 2026: BHD 550.000 (Cash)  │
│  ITEM & SPECS               QTY   RATE  TOTAL │ │   Receipt Voucher #RV-0019         │
│  HP Victus 16 Laptop       1.00 500.00 500.00 │ ├────────────────────────────────────┤
│  • AMD Ryzen 7 7840HS, 16GB DDR5, RTX 4060    │ │ GENERAL LEDGER IMPACT (Balanced)   │
│  • 1TB NVMe SSD, S/N: 5CD34907KL              │ │ Dr 1200 Accounts Rec.      550.000 │
│ ───────────────────────────────────────────── │ │ Cr 2100 Output VAT          50.000 │
│  Subtotal:                           500.000  │ │ Cr 4010 Sales Revenue      500.000 │
│  VAT (10%):                           50.000  │ ├────────────────────────────────────┤
│  TOTAL (BHD):                        550.000  │ │ CUSTOMER TAB SNAPSHOT              │
│  AMOUNT PAID:                        550.000  │ │ Outstanding Balance: BHD 0.000     │
│  BALANCE DUE:                          0.000  │ │ Credit Limit: BHD 2,000.000        │
└───────────────────────────────────────────────┘ └────────────────────────────────────┘
```

#### Key Ergonomic Features of the Full-Page Hub:
1. **`[ ← Back to Invoices ]` Button & `Esc` Key:** Returns to the exact table position and scroll state in 0ms.
2. **Sequential Browsing (`[ < Prev ]` and `[ Next > ]` buttons or `[` and `]` keys):** Allows reviewing 20 invoices in sequence without ever returning to the table.
3. **Full A4 Canvas (Left 65%):** Renders the invoice with proper typography, watermark ribbon (`PAID` in emerald, `OVERDUE` in ruby red), and **multi-line indented technical specs for items like HP Victus Laptops**.
4. **Financial & Action Rail (Right 35%):**
   - **Quick Actions:** Edit, PDF Export, Thermal Print, 1-Click Credit Note issuance.
   - **More Menu (`...`):** `Make Recurring`, `Clone / Duplicate`, `Lock Invoice` (read-only freeze), `Create Debit Note`, `View Raw Journal`.
   - **Payments Received Drawer:** Full breakdown of partial/full payments, payment mode (Cash/Cheque/Benefit/Card), and links to Receipt Vouchers.
   - **Embedded General Ledger Impact:** Displays the atomic double-entry journal lines (`Dr AR 1200`, `Cr Output VAT 2100`, `Cr Sales 4010`) proving ledger balance without scrolling.
   - **Customer Credit Snapshot:** Shows running customer balance and credit limits.

---

### 5.3 Secondary Navigation: The "Smart View" Header with Mouse-Wheel Scroll Quick Switch

To support all 5 document families (Quotes, Invoices, Recurring, Credit Notes, Delivery Notes) **without cluttering the main left navbar or stealing horizontal table space**, Apex implements the **Smart View Header Switcher with Mouse-Wheel Gestures**:

```
┌───────┬──────────────────────────────────────────────────────────────────────────────────────┐
│ MAIN  │ INVOICING HUB                                                          [ + Create ▾] │
│ NAV   │ ▼ Invoices (24)   [🖱️ Scroll wheel to cycle views]                                    │
│       │ ┌───────────────────────────────────────┐                                            │
│ [Dash]│ │ SELECT SALES DOCUMENT VIEW            │                                            │
│ [POS] │ │ • 📄 Invoices                     24  │ [ Q Search invoices...                   ] │
│ [Inv] │ │   🔄 Recurring Invoices            5  │                                            │
│ [Pur] │ │   📋 Estimates / Quotes            8  │ ┌────────────────────────────────────────┐ │
│ [Acc] │ │   ↩️ Credit Notes                  3  │ │ INV #     CUSTOMER   DATE    STATUS    │ │
│ [Set] │ │   🚚 Delivery Notes               12  │ │ INV-0001  Zoul Inc   25 Nov  [PAID]    │ │
│       │ └───────────────────────────────────────┘ │ INV-0002  Al-Moayyed 24 Nov  [OVERDUE] │ │
│       │                                           └────────────────────────────────────────┘ │
└───────┴──────────────────────────────────────────────────────────────────────────────────────┘
```

#### Interaction Physics & Desktop Speed:
1. **Zero-Click Mouse Wheel Scroll:** Hovering the cursor over the `▼ Invoices (24)` header button and scrolling the mouse wheel (or touchpad two-finger flick) **instantly cycles between document views** in 0ms:
   `Invoices` &harr; `Recurring Invoices` &harr; `Estimates / Quotes` &harr; `Credit Notes` &harr; `Delivery Notes`.
2. **Single Click Dropdown:** Clicking the title opens the full popover menu with live record counts, financial totals, and keyboard shortcuts (`1` for Invoices, `2` for Recurring, `3` for Estimates, `4` for Credit Notes).
3. **Zero Screen Space Lost:** 0 pixels of horizontal table width used, and 0 pixels of vertical height wasted.
4. **Zero Left Navbar Clutter:** The left navigation sidebar stays clean, uncluttered, and elegant. Same pattern applies across **Purchases Hub** (`Bills` &harr; `POs` &harr; `Vendor Credits` &harr; `GRNs`) and **Accounting Hub** (`Chart of Accounts` &harr; `Journals` &harr; `Reconciliation` &harr; `Reports`).

### 5.4 Pre-Posting General Ledger Allocation & Human-Centric Error Diagnostic Engine

#### A. Pre-Posting GL Allocation Tray (Enterprise-Grade Ledger Control)
In standard software, accounting is a "black box" — users cannot see or touch the ledger lines before posting. Apex V1.2.0 introduces **Pre-Posting GL Allocation** across Invoices, Bills, Expenses, and Credit Notes.

Below the line item table in the creation modal, an expandable accordion allows accountants and power users to customize how a transaction impacts the General Ledger:

```
┌────────────────────────────────────────────────────────────────────────────────────────┐
│ [▼] ⚙️ General Ledger Accounting Allocation (Auto-Balanced)            [ + Add Line ]   │
├────────────────────────────────────────────────────────────────────────────────────────┤
│ Status:  ● BALANCED (Debit: BHD 550.000  ==  Credit: BHD 550.000)                      │
├──────────────────────────────────────┬─────────────┬─────────────┬─────────────────────┤
│ ACCOUNT / LEDGER                     │ DEBIT (BHD) │ CREDIT(BHD) │ DESCRIPTION / NOTE  │
├──────────────────────────────────────┼─────────────┼─────────────┼─────────────────────┤
│ 1200 - Accounts Receivable           │ [ 550.000 ] │ [   0.000 ] │ Customer Receivable │
│ 4010 - Hardware Sales Revenue        │ [   0.000 ] │ [ 450.000 ] │ HP Victus Laptop    │
│ 4020 - Technical Services Revenue    │ [   0.000 ] │ [  50.000 ] │ OS & Software Setup │
│ 2100 - Output VAT Payable (10%)      │ [   0.000 ] │ [  50.000 ] │ 10% NBR VAT         │
├──────────────────────────────────────┴─────────────┴─────────────┴─────────────────────┤
│ [ ↺ Reset to Defaults ]                     Difference: BHD 0.000  ✓ Ready to Post     │
└────────────────────────────────────────────────────────────────────────────────────────┘
```

#### Core Capabilities:
1. **Auto-Default Populated:** Standard users and cashiers never have to configure this. Apex calculates standard accounts automatically.
2. **Multi-Ledger Split:** Allows splitting revenue or expenses across multiple accounts (e.g. 1 Debit to AR, 2 Credits to Hardware & Services, 1 Credit to VAT).
3. **Live Reactivity:** Editing item quantities or prices above automatically updates the default allocations unless manually locked by the user.

---

#### B. Concise, Actionable Error Diagnostic Standard (Zero Fluff)
Error banners must **never be walls of text**. They must be **one short, punchy sentence** stating what is off and the exact fix:

| Error Scenario | Naive System Message | Apex Concise Diagnostic Message (Compact & Actionable) |
|---|---|---|
| **Out of Balance** | `Unbalanced journal entry.` | **"Out of Balance:** Debits exceed Credits by BHD 10.000. Add BHD 10.000 to Credits." |
| **Subledger AR Mismatch** | `AR validation error.` | **"AR Mismatch:** AR line (500.000) must equal Invoice Total (550.000). Adjust by BHD 50.000." |
| **Unregistered Account** | `Account not found.` | **"Unknown Account '4999':** Not in Chart of Accounts. Select an active account." |
| **Negative Amounts** | `Invalid amount entered.` | **"Negative Amount (-50.000):** Enter positive values in the opposite column instead." |
| **Missing Counterpart** | `Not enough lines.` | **"Incomplete Entry:** Double-entry requires at least one Debit and one Credit line." |

---

### 5.5 Chart of Accounts: Full-Page View Switch (The "Account Ledger Hub")

To match the ergonomic elegance of the Invoice Hub, the **Chart of Accounts** (`frontend/lib/modules/finance/chart_of_accounts_screen.dart`) receives the exact same **Full-Page View Switch** pattern.

#### A. Detailed Teardown: Zoho Books Chart of Accounts vs. Apex Native Hub

From the live inspection of Zoho Books' 9-screen workflow:

| Interaction / Feature | Zoho Books Workflow (Web SaaS) | Why Zoho's UX is Clunky | Apex Native Desktop Solution (V1.2.0) |
|---|---|---|---|
| **Drill-Down Flow** | 1. Click account in list.<br>2. Screen squashes into 250px left strip + right summary pane.<br>3. Right pane shows only 1-2 "Recent Transactions".<br>4. Click `Show more details` link.<br>5. Navigates away completely to `/reports/account-transactions`. | **Fragmented 3-Step Hop:** Users lose their place in the Chart of Accounts. Checking 5 accounts requires 15 clicks back and forth between Accounts and Reports modules. | **1-Click Full-Page Switch:** Clicking any account instantly transitions into the dedicated **Account Ledger Hub**. Pressing `Esc` or clicking `[ ← Back to Accounts ]` returns to the exact table row in 0ms. |
| **Sequential Account Audit** | Not supported. You must exit Reports, return to Accounts, scroll down, and repeat. | Painful for monthly auditing or balancing accounts. | **Sequential Stepper:** `[ < Prev Account ]` / `[ Next Account > ]` buttons and `[` / `]` keyboard shortcuts let accountants inspect every GL account sequentially in seconds. |
| **Deep-Linked Source Documents** | Debit/Credit blue amounts link to source invoice or bill. | Opens web document viewer in a new tab or separate modal. | **Instant Cross-Module Deep Links:** Clicking any reference (`INV-2026-0001`, `BILL-0012`, `RV-0019`) or amount immediately transitions to that document's Full-Page Hub with a `[ ← Back to Account 5010 ]` return pill. |
| **In-Place Editing & Audit Trail** | Edit Account modal with type, name, description, dashboard watchlist. | Generic web form. Edits often lack inline audit diffs. | **In-Place Drawer + Mandatory Audit Logs:** Edit account metadata or post adjusting lines directly. Every change writes an immutable `audit_logs` record (`userId`, `oldValues` vs `newValues` diff, timestamp). |
| **Date & Basis Filtering** | Date Range presets (`This Month`, `This Quarter`, etc.) and `Accrual` vs `Cash` selector. | Standard web dropdowns with page reloads. | **Instant Reactive Filter Bar:** Instant 0ms local SQLite / reactive filtering with date presets, Accrual/Cash toggle, and live balance recalculation. |
| **Export Formats** | PDF, Excel (XLSX), CSV, Print. | Standard file downloads. | **Native Export Drawer:** One-click instant export to formatted PDF, Excel (XLSX), CSV, and thermal/A4 desktop print. |

---

#### B. The Account Ledger Hub Visual Architecture

```
========================================================================================================
[ ← Back to Accounts ]   5010 - Cost of Goods Sold   [ EXPENSE ] [ NORMAL: DEBIT ]   [ < Prev ] [ Next > ]
========================================================================================================
┌─────────────────────────────────────────────────────────────┐ ┌──────────────────────────────────────┐
│            CHRONOLOGICAL ACCOUNT LEDGER (68%)               │ │     ACCOUNT CONTROL RAIL (32%)       │
│                                                             │ ├──────────────────────────────────────┤
│ Date: [ This Month ▾]   Basis: [ Accrual ▾]   [ Q Search ]  │ │ ACCOUNT SUMMARY                      │
│ ─────────────────────────────────────────────────────────── │ │ Closing Balance:      BHD 500.000 Dr │
│ As on 01 Nov 2026   Opening Balance            BHD 0.000    │ │ 30-Day Activity:     + BHD 500.000   │
│ ─────────────────────────────────────────────────────────── │ │ Dashboard Watchlist:  [✓] Monitored  │
│ DATE    REF #      SOURCE DOC / ENTITY    DEBIT      CREDIT │ ├──────────────────────────────────────┤
│ 25 Nov  EXP-0001   Petty Cash (Arnold)   500.000      0.000 │ │ QUICK ACTIONS                        │
│         ↳ Vendor: Arnold • Expense #1   (Blue Link)         │ │ [ ✏️ Edit Account Metadata ]         │
│ ─────────────────────────────────────────────────────────── │ │ [ ➕ New Journal Entry Line ]        │
│ Total Debits & Credits (01 Nov - 30 Nov): 500.000     0.000 │ │ [ ↔️ Transfer Funds ] (Bank/Cash)    │
│ As on 30 Nov 2026   Closing Balance:         BHD 500.000 Dr │ │ [ 📄 Export (PDF / Excel / CSV) ▾]   │
│                                                             │ ├──────────────────────────────────────┤
│                                                             │ │ AUDIT & RECENT MODIFICATIONS         │
│                                                             │ │ • 25 Nov 10:14: Created by MZ        │
│                                                             │ │ • 25 Nov 10:30: Watchlist enabled    │
│                                                             │ │ [ View Full Audit History (3) ]      │
└─────────────────────────────────────────────────────────────┘ └──────────────────────────────────────┘
```

#### C. Core Capabilities of the Account Ledger Hub:
1. **0ms Return & Sequence Browsing:** `Esc` or `[ ← Back to Accounts ]` returns to the exact account row; `[` and `]` step through accounts in numeric code order (`1010` &rarr; `1020` &rarr; `1200` &rarr; `2010` &rarr; `5010`).
2. **Interactive Deep-Links (Blue Links):**
   - Clicking any Reference Number (`INV-2026-0001`, `EXP-0001`) or Amount opens that source document's Full-Page Hub.
   - Clicking an Entity Name (*Arnold*, *Zoul Inc*) opens the Customer or Supplier profile with their complete statement of account.
3. **Mandatory Audit Logging (AGENTS.md & STRIDE):**
   - Every edit to account name, code, category, or description writes directly to `audit_logs` with actor `userId`, previous state, and new state.
   - Adjusting journal lines require an explanation note and are tracked with tamper-proof audit trails.
4. **Rich Filters & Exporting:**
   - Date range selector with presets: `Today`, `This Week`, `This Month`, `This Quarter`, `This Year`, `Custom`.
   - Accounting basis toggle: `Accrual` vs. `Cash`.
   - Export menu: Formatted A4 PDF, Excel (`.xlsx`), CSV, and Print.

---

### 5.6 Document Template Families (5 Distinct Visual Styles)

In commercial business, one visual design does not fit all industries. A high-fashion boutique, a corporate law firm, and a heavy-equipment distributor require radically different presentation styles.

Apex V1.2.0 introduces **5 Dedicated Template Families**, universally applicable across all document types (Invoices, Bills, Quotes, Credit Notes, Delivery Notes, Vouchers):

```
┌────────────────────────────────────────────────────────────────────────────────────────────────────────┐
│                                       THE 5 TEMPLATE FAMILIES                                          │
├─────────────────────┬──────────────────────────┬─────────────────────────────┬─────────────────────────┤
│ TEMPLATE FAMILY     │ VISUAL IDENTITY          │ TYPOGRAPHY & PALETTE        │ BEST FIT INDUSTRY       │
├─────────────────────┼──────────────────────────┼─────────────────────────────┼─────────────────────────┤
│ 1. Apex Modern      │ Contemporary SaaS/Tech,  │ Royal Blue (#1D4ED8), Slate │ Electronics, IT Retail, │
│    (Default)        │ crisp 1px borders,       │ Navy (#0F172A), Inter font, │ Modern B2B SaaS,        │
│                     │ rounded container cards  │ shaded totals callout box   │ Digital Agencies        │
├─────────────────────┼──────────────────────────┼─────────────────────────────┼─────────────────────────┤
│ 2. Classic          │ Traditional enterprise,  │ Charcoal (#1E293B), Formal  │ Law Firms, Audit &      │
│    Executive        │ formal letterhead, double│ Serif / Corporate Sans,     │ Consulting, Corporate   │
│                     │ accounting underlines    │ structured bank IBAN block  │ Trading, Construction   │
├─────────────────────┼──────────────────────────┼─────────────────────────────┼─────────────────────────┤
│ 3. Minimalist       │ Ultra-clean monochrome,  │ Pure Black & White, Swiss   │ Architecture Studios,   │
│    Studio           │ zero box borders, hairline│ Grotesk font, floating     │ High-Fashion Boutiques, │
│                     │ dividers, airy whitespace│ tabular totals, micro-logo  │ Luxury Creative Agencies│
├─────────────────────┼──────────────────────────┼─────────────────────────────┼─────────────────────────┤
│ 4. Industrial       │ High data-density grid,  │ Steel Blue (#334155), Zebra │ Wholesale Distributors, │
│    Compact          │ alternating zebra rows,  │ striping, Monospace SKU &   │ Auto Parts, Hardware,   │
│                     │ 25+ lines per A4 page    │ Barcode, boxed dispatch info│ Logistics, FMCG         │
├─────────────────────┼──────────────────────────┼─────────────────────────────┼─────────────────────────┤
│ 5. Emerald          │ Friendly premium retail, │ Emerald Green (#065F46),    │ Premium Retail, Salons, │
│    Commercial       │ soft sage green card,    │ rounded modern typography,  │ Medical & Wellness,     │
│                     │ watermark ribbon stamp   │ payment breakdown badges    │ Hospitality & Specialty │
└─────────────────────┴──────────────────────────┴─────────────────────────────┴─────────────────────────┘
```

#### Key Architecture & Interaction Capabilities:
1. **Universal Multi-Document Inheritance:**
   - Selecting a template family styles the entire document lifecycle consistently: `Estimate` &rarr; `Tax Invoice` &rarr; `Delivery Note` &rarr; `Credit Note` &rarr; `Receipt Voucher`.
2. **Company Default + 1-Click Per-Document Override:**
   - Companies set their default template family in Settings (`Company.defaultTemplateFamily`).
   - During creation or inside the Full-Page Hub, users can toggle the template family in 1 click (e.g. using `Apex Modern` for standard orders, but switching to `Industrial Compact` for a 40-item bulk delivery slip).
3. **Hardware Specifications Adaptation (HP Victus Specs):**
   - In **Apex Modern** & **Emerald**: Specs render in an elegant indented tinted micro-card beneath the bold item title.
   - In **Classic Executive**: Specs render as traditional indented italicized memorandum text.
   - In **Minimalist**: Specs render as clean hairline-separated micro-metadata.
   - In **Industrial Compact**: Specs condense into a tight secondary row with bold Serial Numbers (`S/N: 5CD34907KL`) optimized for barcode scanning.

---

### 5.7 Typography & Brand Identity Redesign (Plus Jakarta Sans & Modern Geometric Logo)

To eliminate generic typography and give Apex a **distinctive, high-precision, executive aesthetic**:
1. **Global Typography Switch (`Plus Jakarta Sans`):**
   - Replace standard Inter with **Plus Jakarta Sans** across `AppTheme`, `AppTypography`, and all desktop cards.
   - Designed specifically for modern UI and fintech: geometric letterforms, crystal-clear readability at small font sizes (11px–13px), and tabular figures for numbers and BHD amounts.
2. **Apex Logo Mark Redesign:**
   - Eliminate generic text or AI-generated clipart.
   - Adopt a sharp, architectural geometric mark: a stylized, razor-sharp delta peak (Apex) paired with crisp tracking in `Plus Jakarta Sans SemiBold` (`A P E X`).
   - High-contrast, monochromatic or Royal Blue (`#1D4ED8`) execution that scales crisply from a 16px favicon/appbar icon to A4 invoice letterheads.

---

### 5.8 Splash & Loading Screen Overhaul (Zero AI Slop)

The current loading screen with exaggerated sci-fi glowing circles, radial neon gradients, and fake ticker text (*"Securing Financial Enclave..."*) is completely removed.

**New Minimalist Desktop Bootstrap Screen:**
```
┌────────────────────────────────────────────────────────────────────────┐
│                                                                        │
│                               ▲                                        │
│                           A P E X                                      │
│                                                                        │
│                      [ ━━━━━●──────────── ]                            │
│                        Loading Workspace...                            │
│                                                                        │
│                                                               v1.2.0   │
└────────────────────────────────────────────────────────────────────────┘
```
- **Aesthetic:** Deep slate background (`#0F172A`) or clean light canvas.
- **Logo:** Solid, crisp geometric Apex emblem.
- **Progress:** A single, sleek 2px indeterminate progress micro-bar in Royal Blue (`#1D4ED8`).
- **Status:** Subtle, authentic status label (`Loading workspace...`, `Syncing local ledger...`).
- **Version:** Quiet `v1.2.0` badge in the bottom right corner.
- **Total Duration:** 0ms-400ms instant transition into the dashboard.

---

### 5.9 POS Receipt & Document Print Customization Engine (Settings)

Every visual and textual detail printed on **POS Thermal Receipts (80mm/58mm)** and **A4 Invoices** is now fully customizable in `Settings > Print & Receipt Customization`:

```
┌────────────────────────────────────────────────────────────────────────────────────────┐
│ PRINT & RECEIPT CUSTOMIZATION SETTINGS                                 [ Save Changes ]│
├────────────────────────────────────────────────────────────────────────────────────────┤
│ STORE HEADER & BRANDING                                                                │
│ Store Display Name:    [ Apex Computer Systems W.L.L.                                ] │
│ Header Tagline:        [ High Performance Computing & Official Warranty Center      ] │
│ Contact Numbers:       [ +973 17 000 000 / +973 39 000 000                          ] │
│ Social / Website:      [ www.apexerp.bh  •  @apex.bh                                 ] │
├────────────────────────────────────────────────────────────────────────────────────────┤
│ STATUTORY & TAX REGISTRATION                                                           │
│ Commercial Reg (CR):   [ CR-123456-1      ]  [✓] Show CR Number on Receipts            │
│ Tax Reg (TRN / VAT):   [ 200001234500002  ]  [✓] Show TRN on Receipts                  │
├────────────────────────────────────────────────────────────────────────────────────────┤
│ LAYOUT & BARCODE CONTROLS                                                              │
│ Paper Width:           (●) 80mm Standard    ( ) 58mm Condensed                         │
│ Receipt Barcode:       [✓] Print scannable receipt barcode at bottom                   │
│ Cashier Name:          [✓] Show serving cashier name                                   │
│ Customer Tax Details:  [✓] Show customer TRN on B2B invoices                           │
├────────────────────────────────────────────────────────────────────────────────────────┤
│ RETURN POLICY & FOOTER TEXT                                                            │
│ Return / Exchange:     [ Goods returnable within 3 days with original invoice & tags. ]│
│ Custom Footer Note:    [ Thank you for choosing Apex! Follow us on Instagram @apex.bh ]│
└────────────────────────────────────────────────────────────────────────────────────────┘
```

All fields persist to local SQLite and sync with company preferences, dynamically feeding the thermal receipt builder and PDF generators.

---

### 5.10 100% Local-First Data Engine & Scheduled Cloud Backup Architecture

To eliminate slow network spinners, failed cloud loads, and UI freezes:
1. **Local SQLite is the Single Source of Truth for Daily Operations:**
   - All POS checkouts, inventory lookups, product barcode scans, and invoice view switches operate **100% locally against the local SQLite database in 0ms**.
   - Navigating between Invoices, Chart of Accounts, and Inventory has **zero network latency** and never gets stuck on a loading screen.
2. **Hourly Background Cloud Backup Worker:**
   - Data movement to the cloud takes place as a silent, non-blocking background worker.
   - Configurable sync interval: **Hourly (Default)**, Every 4 Hours, Daily, or Manual.
   - A quiet sync pill in the status bar shows: `● Cloud Backup: Up to date (10:00 AM)` with a 1-click `[ Backup Now ]` trigger.
   - Offline resilience: Work continuous for days offline; transactions queue locally with cryptographically tamper-evident IDs and batch-upload during the hourly sync window.

---

## 6. Database Schema Expansion (Prisma & SQLite)

```prisma
// Expanded in V1.2.0

model Product {
  id               String   @id @default(uuid())
  companyId        String   @map("company_id")
  categoryId       String?  @map("category_id")
  name             String
  sku              String
  barcode          String?
  unit             String   @default("pcs")
  purchaseCost     Decimal  @default(0) @map("purchase_cost") @db.Decimal(18, 3)
  sellingPrice     Decimal  @default(0) @map("selling_price") @db.Decimal(18, 3)
  stockQuantity    Decimal  @default(0) @map("stock_quantity") @db.Decimal(18, 3)
  reorderThreshold Decimal  @default(5) @map("reorder_threshold") @db.Decimal(18, 3)
  taxRate          Decimal  @default(0.10) @map("tax_rate") @db.Decimal(5, 4)
  description      String?  @db.Text // Technical specifications (RAM, CPU, Display, Warranty, etc.)
  isActive         Boolean  @default(true) @map("is_active")
  createdAt        DateTime @default(now()) @map("created_at")
  updatedAt        DateTime @updatedAt @map("updated_at")

  company           Company            @relation(fields: [companyId], references: [id], onDelete: Cascade)
  category          ProductCategory?   @relation(fields: [categoryId], references: [id])
  stockMovements    StockMovement[]
  saleLines         SaleLine[]
  invoiceLines      InvoiceLine[]
  purchaseBillItems PurchaseBillItem[]

  @@unique([companyId, sku])
  @@index([companyId, barcode])
  @@map("products")
}

model Invoice {
  id                 String        @id @default(uuid())
  companyId          String        @map("company_id")
  saleId             String?       @unique @map("sale_id")
  customerId         String?       @map("customer_id")
  invoiceNumber      String        @map("invoice_number") // INV-2026-0001
  orderNumber        String?       @map("order_number")   // Customer PO Reference
  subject            String?       // Summary headline of invoice
  invoiceType        String        @default("SALES") @map("invoice_type")
  issueDate          DateTime      @default(now()) @map("issue_date") @db.Date
  paymentTerms       String        @default("DUE_ON_RECEIPT") @map("payment_terms") // DUE_ON_RECEIPT, NET_15, NET_30, NET_60, CUSTOM
  dueDate            DateTime      @map("due_date") @db.Date
  isTaxInclusive     Boolean       @default(false) @map("is_tax_inclusive")
  subtotal           Decimal       @db.Decimal(18, 3)
  taxTotal           Decimal       @map("tax_total") @db.Decimal(18, 3)
  total              Decimal       @db.Decimal(18, 3)
  amountPaid         Decimal       @default(0) @map("amount_paid") @db.Decimal(18, 3)
  status             InvoiceStatus @default(ISSUED)
  customerNotes      String?       @map("customer_notes") @db.Text
  termsAndConditions String?       @map("terms_and_conditions") @db.Text
  templateFamily     String        @default("APEX_MODERN") @map("template_family") // APEX_MODERN, CLASSIC_EXECUTIVE, MINIMALIST_STUDIO, INDUSTRIAL_COMPACT, EMERALD_RETAIL
  pdfUrl             String?       @map("pdf_url")
  createdAt          DateTime      @default(now()) @map("created_at")

  company  Company       @relation(fields: [companyId], references: [id], onDelete: Cascade)
  sale     Sale?         @relation(fields: [saleId], references: [id])
  customer Customer?     @relation(fields: [customerId], references: [id])
  lines    InvoiceLine[]

  @@unique([companyId, invoiceNumber])
  @@index([companyId, status])
  @@map("invoices")
}

model InvoiceLine {
  id             String   @id @default(uuid())
  invoiceId      String   @map("invoice_id")
  productId      String?  @map("product_id")
  description    String   // Item title
  specifications String?  @db.Text // Technical specs, RAM, S/N, Warranty details
  quantity       Decimal  @db.Decimal(18, 3)
  unitPrice      Decimal  @map("unit_price") @db.Decimal(18, 3)
  discountRate   Decimal? @default(0) @map("discount_rate") @db.Decimal(5, 2)
  discountAmount Decimal? @default(0) @map("discount_amount") @db.Decimal(18, 3)
  taxRate        Decimal  @default(0.10) @map("tax_rate") @db.Decimal(5, 4)
  taxAmount      Decimal  @map("tax_amount") @db.Decimal(18, 3)
  lineTotal      Decimal  @map("line_total") @db.Decimal(18, 3)

  invoice Invoice  @relation(fields: [invoiceId], references: [id], onDelete: Cascade)
  product Product? @relation(fields: [productId], references: [id])

  @@map("invoice_lines")
}

model CreditNote {
  id              String           @id @default(uuid())
  companyId       String
  creditNoteNumber String          // CN-2026-0001
  invoiceId       String?
  customerId      String
  issueDate       DateTime         @default(now())
  reason          String?
  subtotal        Decimal          @db.Decimal(18, 3)
  taxAmount       Decimal          @db.Decimal(18, 3)
  totalAmount     Decimal          @db.Decimal(18, 3)
  restockItems    Boolean          @default(false)
  status          CreditNoteStatus @default(ISSUED)
  journalEntryId  String?
  createdBy       String
  createdAt       DateTime         @default(now())
  updatedAt       DateTime         @updatedAt

  company         Company          @relation(fields: [companyId], references: [id], onDelete: Cascade)
  customer        Customer         @relation(fields: [customerId], references: [id])
  invoice         Invoice?         @relation(fields: [invoiceId], references: [id])
  items           CreditNoteItem[]

  @@unique([companyId, creditNoteNumber])
  @@index([companyId, customerId])
}

model CreditNoteItem {
  id             String     @id @default(uuid())
  creditNoteId   String
  productId      String?
  description    String
  specifications String?    @db.Text
  quantity       Decimal    @db.Decimal(18, 3)
  unitPrice      Decimal    @db.Decimal(18, 3)
  taxRate        Decimal    @db.Decimal(5, 2)
  taxAmount      Decimal    @db.Decimal(18, 3)
  totalAmount    Decimal    @db.Decimal(18, 3)

  creditNote     CreditNote @relation(fields: [creditNoteId], references: [id], onDelete: Cascade)
  product        Product?   @relation(fields: [productId], references: [id])
}

model Estimate {
  id             String         @id @default(uuid())
  companyId      String
  estimateNumber String         // EST-2026-0001
  customerId     String
  orderNumber    String?
  subject        String?
  issueDate      DateTime       @default(now())
  expiryDate     DateTime
  subtotal       Decimal        @db.Decimal(18, 3)
  taxAmount      Decimal        @db.Decimal(18, 3)
  totalAmount    Decimal        @db.Decimal(18, 3)
  customerNotes  String?        @db.Text
  terms          String?        @db.Text
  status         EstimateStatus @default(PENDING)
  convertedInvoiceId String?
  createdBy      String
  createdAt      DateTime       @default(now())
  updatedAt      DateTime       @updatedAt

  company        Company        @relation(fields: [companyId], references: [id], onDelete: Cascade)
  customer       Customer       @relation(fields: [customerId], references: [id])
  items          EstimateItem[]

  @@unique([companyId, estimateNumber])
}

model EstimateItem {
  id             String   @id @default(uuid())
  estimateId     String
  productId      String?
  description    String
  specifications String?  @db.Text
  quantity       Decimal  @db.Decimal(18, 3)
  unitPrice      Decimal  @db.Decimal(18, 3)
  discountAmount Decimal? @default(0) @db.Decimal(18, 3)
  taxRate        Decimal  @db.Decimal(5, 2)
  taxAmount      Decimal  @db.Decimal(18, 3)
  totalAmount    Decimal  @db.Decimal(18, 3)

  estimate       Estimate @relation(fields: [estimateId], references: [id], onDelete: Cascade)
  product        Product? @relation(fields: [productId], references: [id])
}

model PurchaseOrder {
  id           String              @id @default(uuid())
  companyId    String
  poNumber     String              // PO-2026-0001
  supplierId   String
  orderDate    DateTime            @default(now())
  expectedDate DateTime?
  subtotal     Decimal             @db.Decimal(18, 3)
  taxAmount    Decimal             @db.Decimal(18, 3)
  totalAmount  Decimal             @db.Decimal(18, 3)
  notes        String?
  status       PurchaseOrderStatus @default(DRAFT)
  createdBy    String
  createdAt    DateTime            @default(now())
  updatedAt    DateTime            @updatedAt

  company      Company             @relation(fields: [companyId], references: [id], onDelete: Cascade)
  supplier     Supplier            @relation(fields: [supplierId], references: [id])
  items        PurchaseOrderItem[]

  @@unique([companyId, poNumber])
}

model PurchaseOrderItem {
  id             String        @id @default(uuid())
  poId           String
  productId      String?
  description    String
  specifications String?       @db.Text
  quantity       Decimal       @db.Decimal(18, 3)
  receivedQty    Decimal       @default(0) @db.Decimal(18, 3)
  unitPrice      Decimal       @db.Decimal(18, 3)
  taxRate        Decimal       @db.Decimal(5, 2)
  taxAmount      Decimal       @db.Decimal(18, 3)
  totalAmount    Decimal       @db.Decimal(18, 3)

  po             PurchaseOrder @relation(fields: [poId], references: [id], onDelete: Cascade)
  product        Product?      @relation(fields: [productId], references: [id])
}

model VendorCredit {
  id             String             @id @default(uuid())
  companyId      String
  creditNumber   String            // VC-2026-0001
  billId         String?
  supplierId     String
  issueDate      DateTime           @default(now())
  subtotal       Decimal            @db.Decimal(18, 3)
  taxAmount      Decimal            @db.Decimal(18, 3)
  totalAmount    Decimal            @db.Decimal(18, 3)
  status         VendorCreditStatus @default(OPEN)
  journalEntryId String?
  createdBy      String
  createdAt      DateTime           @default(now())
  updatedAt      DateTime           @updatedAt

  company        Company            @relation(fields: [companyId], references: [id], onDelete: Cascade)
  supplier       Supplier           @relation(fields: [supplierId], references: [id])
  bill           PurchaseBill?      @relation(fields: [billId], references: [id])
  items          VendorCreditItem[]

  @@unique([companyId, creditNumber])
}

model VendorCreditItem {
  id             String       @id @default(uuid())
  vendorCreditId String
  productId      String?
  description    String
  quantity       Decimal      @db.Decimal(18, 3)
  unitPrice      Decimal      @db.Decimal(18, 3)
  taxRate        Decimal      @db.Decimal(5, 2)
  taxAmount      Decimal      @db.Decimal(18, 3)
  totalAmount    Decimal      @db.Decimal(18, 3)

  vendorCredit   VendorCredit @relation(fields: [vendorCreditId], references: [id], onDelete: Cascade)
  product        Product?     @relation(fields: [productId], references: [id])
}

model BankReconciliation {
  id               String                     @id @default(uuid())
  companyId        String
  bankAccountId    String                     // Account 1020
  statementDate    DateTime
  statementBalance Decimal                    @db.Decimal(18, 3)
  ledgerBalance    Decimal                    @db.Decimal(18, 3)
  difference       Decimal                    @db.Decimal(18, 3)
  status           ReconciliationStatus       @default(IN_PROGRESS)
  completedAt      DateTime?
  createdBy        String
  createdAt        DateTime                   @default(now())
  updatedAt        DateTime                   @updatedAt

  company          Company                    @relation(fields: [companyId], references: [id], onDelete: Cascade)
  lines            BankReconciliationLine[]
}

model BankReconciliationLine {
  id               String             @id @default(uuid())
  reconciliationId String
  journalLineId    String?
  transactionDate  DateTime
  reference        String?
  amount           Decimal            @db.Decimal(18, 3)
  isMatched        Boolean            @default(false)

  reconciliation   BankReconciliation @relation(fields: [reconciliationId], references: [id], onDelete: Cascade)
  journalLine      JournalLine?       @relation(fields: [journalLineId], references: [id])
}

model TermsAcceptanceLog {
  id          String   @id @default(uuid())
  userId      String   @map("user_id")
  version     String   // e.g. "1.0.0"
  document    String   @default("TERMS_OF_SERVICE") // TERMS_OF_SERVICE, PRIVACY_POLICY
  ipAddress   String?  @map("ip_address")
  userAgent   String?  @map("user_agent")
  acceptedAt  DateTime @default(now()) @map("accepted_at")

  user        User     @relation(fields: [userId], references: [id], onDelete: Cascade)

  @@index([userId, version])
  @@map("terms_acceptance_logs")
}
```

---

## 7. Security & Verification Framework (AGENTS.md & Compliance Requirements)

### STRIDE Assessment
- **Spoofing:** All voucher, credit note, estimate generation, and legal acceptance endpoints derive `companyId` and `userId` strictly from verified JWT `request.tenantContext`.
- **Tampering:** Credit notes and vendor credits post immutable journal entries. Non-posting documents (estimates, delivery notes) have strict state transitions (`PENDING` &rarr; `CONVERTED`). ToS clickwrap logs are append-only.
- **Repudiation:** Every issued credit note, quote conversion, reconciliation approval, and Terms of Service acceptance is immutably logged in `audit_logs` with actor `userId`, client IP, and timestamp.
- **Information Disclosure:** Customer/Supplier queries enforce strict multi-tenant filtering. Delivery notes explicitly redact product cost and accounting margin details.
- **Denial of Service:** Paginated endpoints (`limit: 50`) for all document tables. Batch reconciliation lines bounded to 1,000 records per upload.
- **Elevation of Privilege:** RBAC checks enforce `INVOICING_EDIT`, `PURCHASES_EDIT`, and `ACCOUNTING_WRITE` permissions before document generation or ledger mutation.

### Terms of Service & Clickwrap Legal Compliance
- **Zero-Bypass Backend Enforcement:** Fastify guard `requireTermsAccepted` checks `user.tosAcceptedVersion === CURRENT_TERMS_VERSION`. Unaccepted accounts are blocked (`403 TERMS_ACCEPTANCE_REQUIRED`) from accessing POS, Invoicing, Inventory, and Accounting APIs until clickwrap acceptance is executed.
- **Audit-Grade Acceptance Logging:** Every acceptance writes to `terms_acceptance_logs` and `audit_logs` capturing user ID, ToS version, client IP, device user-agent, and ISO-8601 UTC timestamp.
- **Statutory Document Retention:** Accounting records and invoices comply with the mandatory 10-year retention rule under Bahrain VAT Law and NBR regulations.

### Financial Integrity Standards
- All calculations executed in `BHDDecimal` (3-decimal places, `ROUND_HALF_UP`).
- No floating-point math anywhere in frontend or backend.
- Atomic `rawPrisma.$transaction` guarantees that credit notes simultaneously debit Revenue/Tax, credit AR, restock inventory (if flagged), and emit audit entries.

---

## 8. Phased Implementation Roadmap (V1.2.0)

```mermaid
timeline
    title Apex V1.2.0 Implementation Sequence
    Phase 1 : Item Specifications Master & Invoice Line Specs : Prisma & SQLite Migration : Flutter Spec Tray
    Phase 2 : Credit Notes & Vendor Credits : Legal NBR Tax Reversals : GL Auto-Posting
    Phase 3 : Estimates & Purchase Orders : Pre-Sales Pipelines : 1-Click Conversions
    Phase 4 : Vouchers & Delivery Notes : Payment/Receipt Vouchers : Warehouse Dispatch
    Phase 5 : Bank Reconciliation : CSV/OFX Import : Ledger Match Engine : Final Release
```

### Phase 1: Item Specifications Master, Full-Page Invoice Hub, Chart of Accounts Hub & Terms of Service Engine (Immediate Priority)
- [ ] Add `description` / `specifications` to Prisma `Product` and `InvoiceLine` models.
- [ ] Add `tosAcceptedVersion`, `tosAcceptedAt`, `tosAcceptedIp` to Prisma `User` and create `TermsAcceptanceLog` table.
- [ ] Draft `docs/legal/terms-of-service-DRAFT.md` and `docs/legal/privacy-policy-DRAFT.md` tailored for Bahrain SaaS operations (Decree 54/2018 & PDPL).
- [ ] Implement Fastify `requireTermsAccepted` guard blocking business endpoints (`403 TERMS_ACCEPTANCE_REQUIRED`) until current ToS version is agreed.
- [ ] Implement Flutter & Admin non-dismissible Terms of Service acceptance dialog recording timestamp, IP, and immutable audit logs.
- [ ] Add SQLite migration in Flutter for `products.specifications` and `invoice_lines.specifications`.
- [ ] Update Inventory "New/Edit Product" modal with technical specifications editor (RAM, Display, GPU, Battery, Storage, etc.).
- [ ] Revamp `_CreateInvoiceModal` in `invoicing_screen.dart`:
  - Item selector that auto-populates technical specs.
  - Collapsible inline Spec Tray (`Ctrl+E`) for adding serial numbers/warranty notes.
  - Payment Terms selector (`Due on Receipt`, `Net 15`, `Net 30`, `Net 60`) with auto Due Date recalculation.
  - Dedicated Order Number, Subject, and Tax-Inclusive toggle fields.
  - Distinct Customer Notes vs. Terms & Conditions blocks.
  - **Pre-Posting GL Allocation Tray:** Live double-entry preview with live status chip, custom multi-ledger splits (e.g. 1 Debit, 2 Credits), and "Reset to Defaults".
  - **Human-Centric Error Diagnostic Engine:** Error states explicitly state what went wrong with exact numbers and clear instructions to fix balance or accounts.
- [ ] Implement **Smart View Header** (`▼ Invoices`) with **Mouse-Wheel Scroll Gesture** in Flutter:
  - Scroll mouse wheel over badge to instantly cycle between: Invoices, Recurring, Quotes, Credit Notes.
  - Click to open full popover menu with live counts and descriptions.
  - Zero left navbar clutter, zero vertical/horizontal space lost.
- [ ] Implement **Full-Page View Switch (Option 1)** on invoice row click:
  - Transition cleanly from table into full-screen Invoice Hub (`_selectedInvoice != null`).
  - Top bar with `[ ← Back to Invoices ]` (`Esc`) and `[ < Prev ]` / `[ Next > ]` (`[` / `]`).
  - Left canvas (65%): A4 Tax Invoice document preview with vector `PAID`/`OVERDUE` stamp and indented technical specs (HP Victus specs).
  - Right rail (35%): Financial & Action Rail (Quick actions, More actions menu with Recurring/Clone/Lock, Payments Received breakdown, Embedded General Ledger Journal Entry tab `Dr AR 1200`, `Cr Output VAT 2100`, `Cr Sales 4010`, Customer credit balance).
- [ ] Implement **Full-Page View Switch (Option 1)** for **Chart of Accounts** in `chart_of_accounts_screen.dart`:
  - Transition from master accounts table into full-screen **Account Ledger Hub** (`_selectedAccount != null`).
  - Top bar with `[ ← Back to Accounts ]` (`Esc`), Account Code/Name badge, category chips, and sequential `< Prev` / `Next >`.
  - Left canvas (68%): Chronological running ledger transaction lines with Date, Ref #, Entity, Description, Debit, Credit, and Running Balance.
  - Right rail (32%): Account Summary KPI card, Quick Actions (`+ New Journal`, `Transfer`, `Export`), and Subledger debtor/creditor breakdowns.
- [ ] Implement **5 Document Template Families Engine** (Flutter Canvas & PDF Generator):
  - `Apex Modern` (Contemporary SaaS / Tech with Royal Blue `#1D4ED8`)
  - `Classic Executive` (Traditional Enterprise / Corporate Serif & double underlines)
  - `Minimalist Studio` (Swiss clean monochrome black & white with hairline dividers)
  - `Industrial Compact` (High data-density zebra rows, 25+ lines/page, monospace barcodes)
  - `Emerald Commercial` (Premium retail / boutique with emerald cards & watermark ribbons)
  - Add 1-click template family switcher in the Invoice Hub and creation modals.
- [ ] Update Tax Invoice PDF generator to render bold item names with elegant indented specs across all 5 template styles.
- [ ] **Global Typography & Apex Logo Redesign:** Switch entire Flutter app to **Plus Jakarta Sans** with tabular financial figures, and implement sharp geometric Apex delta-peak logo mark.
- [ ] **Splash & Loading Screen Overhaul:** Replace glowing AI-slop sci-fi loader with minimal, ultra-clean slate desktop bootstrap bar (0ms-400ms duration).
- [ ] **Fix Permissions Catalog Display Bug:** Resolve data key mismatch in `apex_store.dart` (`categories` mapping) so role permissions render cleanly.
- [ ] **POS Receipt & Document Print Customization in Settings:** Add fields for store header, phone, website, CR/TRN toggles, return & exchange policy, and barcode visibility.
- [ ] **100% Local-First Engine & Hourly Cloud Backup:** Guarantee 0ms local SQLite reads/writes for all daily operations, with background hourly sync worker and manual "Backup Now" trigger.
- [ ] **Sync Apex Operating Manual (`docs/apex-docs.html`):** Update documentation to reflect all V1.2.0 additions, document taxonomy, templates, and accounting invariants.

### Phase 2: Credit Notes & Vendor Credits
- [ ] Add Prisma models & SQLite local schema for `CreditNote`, `CreditNoteItem`, `VendorCredit`, `VendorCreditItem`.
- [ ] Implement `rules/credit-note.rule.ts` in `TransactionEngine` (`Dr 4010`, `Dr 2100`, `Cr 1200`).
- [ ] Backend routes for Credit Notes & Vendor Credits with strict tenant isolation.
- [ ] Flutter UI: Credit Note creation modal from Invoice view and standalone tab.

### Phase 3: Estimates & Purchase Orders
- [ ] Add `Estimate` and `PurchaseOrder` schemas with `DocumentSequence` support (`EST-XXXX`, `PO-XXXX`).
- [ ] Non-posting workflow controllers and 1-click `Convert to Invoice` / `Convert to Bill`.
- [ ] Flutter UI: Estimates management tab and Purchase Orders view.

### Phase 4: Payment/Receipt Vouchers & Delivery Notes
- [ ] Standardized `ReceiptVoucher` and `PaymentVoucher` numbering and PDF layout.
- [ ] Delivery Note generator from Invoices (packing checklist, price redaction).

### Phase 5: Bank Reconciliation Engine & Final Release
- [ ] Backend bank statement parser (CSV/OFX) and account `1020` match engine.
- [ ] Flutter Bank Reconciliation view.
- [ ] Update `docs/apex-docs.html` and bump version to **`v1.2.0`**.
