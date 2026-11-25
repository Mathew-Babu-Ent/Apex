# Apex Commercial SaaS Agreement & Terms of Service (DRAFT)

**Document Version:** 1.0.0  
**Effective Date:** 25 November 2026  
**Governing Jurisdiction:** Kingdom of Bahrain  
**Notice:** *This draft agreement must be reviewed by legal counsel before public commercial execution.*

---

## 1. Acceptance of Terms

By registering, logging in, clicking "I Agree", or operating the **Apex** desktop, mobile, or cloud interface ("Software", "Service"), the individual or legal business entity ("Customer", "Subscriber", "User") agrees to be bound by these Terms of Service.

If an individual accepts on behalf of an employer or commercial company (e.g. W.L.L., B.S.C., or Individual Establishment registered with the Bahrain Ministry of Industry and Commerce), that individual warrants and represents that they possess the legal corporate authority to bind that entity.

---

## 2. Description of Service

Apex is a multi-tenant commercial Point of Sale (POS), Inventory Control, Double-Entry Accounting, and Tax Document suite operating across local-first desktop runtimes and synchronized cloud infrastructure.

Apex provides:
1. Operational point-of-sale checkout and receipt printing.
2. Perpetual inventory tracking with Weighted Average Costing (AVCO).
3. Commercial document management (Tax Invoices, Credit Notes, Purchase Orders, Vouchers).
4. Statutory double-entry General Ledger bookkeeping compliant with Bahrain National Bureau for Revenue (NBR) standards.
5. Local SQLite caching and scheduled encrypted cloud backup replication.

---

## 3. Account Security & Responsibilities

1. **Authentication & Credentials:** Subscribers must maintain strict confidentiality of authentication credentials. Sharing credentials across multiple staff members is strictly prohibited; separate staff accounts with discrete role-based permissions (Cashier, Accountant, Admin) must be issued.
2. **Multi-Factor Authentication (MFA):** Company owners and users possessing financial approval or administrative permissions are required to maintain active TOTP MFA.
3. **Audit Attribution:** All transactional operations, line adjustments, voided sales, and manual journal postings are permanently linked to the authenticated user ID and timestamped in the company's immutable audit log.

---

## 4. Multi-Tenant Isolation & Customer Data Ownership

1. **Ownership:** The Customer retains 100% full legal ownership of all proprietary business data, customer records, inventory catalogs, transaction records, and financial ledger lines entered into Apex.
2. **Limited License to Host:** The Customer grants Apex a limited, non-exclusive, non-transferable license strictly to host, cache, back up, and process customer data as necessary to provide the SaaS service.
3. **Tenant Boundary Guarantee:** Apex enforces logical database isolation (`company_id` segregation). Under no circumstance shall Customer data be combined, aggregated, or accessible by any other tenant or third party without explicit legal process.

---

## 5. Bahrain Legal & Statutory Compliance

1. **Electronic Transactions (Decree No. 54 of 2018):** All electronic invoices, receipt vouchers, digital records, and clickwrap acceptance logs generated in Apex constitute valid electronic records under Bahrain Decree No. 54 of 2018.
2. **Personal Data Protection (Law No. 30 of 2018 - PDPL):**
   - The Customer acts as **Data Controller** regarding personal information of their own customers and employees.
   - Apex acts strictly as **Data Processor**, processing such data solely in accordance with Customer instructions and Bahrain PDPL provisions.
3. **NBR VAT & Record Retention (10-Year Requirement):**
   - In compliance with Bahrain National Bureau for Revenue (NBR) regulations, Customer accounting records, posted tax invoices, and credit notes are subject to a **mandatory 10-year retention period** (15 years for real estate assets).
   - Once posted, tax invoices and general ledger lines cannot be deleted or silently altered. Corrections must be executed via formal Tax Credit Notes or reversing journal entries.

---

## 6. Service Availability, Local-First Guarantee & Backups

1. **Local-First Continuous Operation:** Apex is engineered as a local-first software. In the event of internet service disruptions, POS checkout, receipt printing, and local inventory tracking remain fully operational on the local workstation.
2. **Scheduled Cloud Replication:** Local transactions queue securely and synchronize with the cloud cluster at scheduled intervals (default: hourly).
3. **Data Export & Exit:** In accordance with modern data portability standards, Customers may export their complete business records (JSON, CSV, PDF) at any time.

---

## 7. Prohibited Uses

Subscribers agree not to:
- Attempt to circumvent multi-tenant access controls, authentication checks, or API authorization guards.
- Reverse-engineer, decompile, or disassemble binary components of the software.
- Post fraudulent, intentionally fictitious, or illegal transactions violating Bahrain financial regulations.
- Use automated scripts to overwhelm or disrupt the cloud synchronization infrastructure.

---

## 8. Limitation of Liability

Apex provides accounting calculations (including BHD 3-decimal rounding and double-entry balance validation) as an administrative tool. The Customer remains solely responsible for the legal accuracy of their tax filings, corporate declarations, and statutory submissions to the Bahrain National Bureau for Revenue (NBR).

---

## 9. Governing Law & Dispute Resolution

This Agreement shall be governed by and construed in accordance with the laws of the **Kingdom of Bahrain**. Any dispute arising under or in connection with this Agreement shall be subject to the exclusive jurisdiction of the competent courts of Bahrain.
