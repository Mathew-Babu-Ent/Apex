# Apex Privacy Policy (DRAFT)

**Document Version:** 1.2.2  
**Effective Date:** 25 November 2026  
**Governing Jurisdiction:** Kingdom of Bahrain (Law No. 30 of 2018 - Personal Data Protection Law "PDPL")  
**Notice:** *This draft policy must be reviewed by legal counsel before public commercial execution.*

---

## 1. Introduction & Scope

Apex ("Software", "Service", "We", "Us") operates as a cloud-synchronized commercial Point of Sale and Double-Entry ERP system for enterprises operating in the Kingdom of Bahrain and the GCC. We respect your privacy and are committed to protecting personal data in compliance with Bahrain Law No. 30 of 2018 (PDPL).

This Privacy Policy explains how personal data is collected, stored, processed, and safeguarded when using Apex.

---

## 2. Roles of the Parties (Controller vs. Processor)

1. **Apex as Data Controller:**
   Apex acts as a Data Controller with respect to:
   - Account registration data of subscribers and authorized users (Name, business email, phone number, login credentials, IP address).
   - Billing and subscription records.
   - Terms acceptance timestamps, device identifiers, and security audit logs.

2. **Apex as Data Processor:**
   Apex acts strictly as a Data Processor regarding:
   - End-customer records, contact lists, and transaction histories entered by our Subscribers.
   - Employee payroll and cashier attendance records.
   - Supplier names, phone numbers, and bank account details.
   The Subscriber remains the **Data Controller** for all tenant business records entered into the application.

---

## 3. Categories of Data Collected

1. **User Identity & Access Credentials:** Full name, corporate email address, hashed passwords (bcrypt), TOTP MFA seeds, assigned roles, and permission levels.
2. **Business Metadata:** Company legal name, Commercial Registration (CR) number, NBR VAT Tax Registration Number (TRN), registered business address, telephone numbers, and corporate bank details.
3. **Audit Trails & Security Telemetry:** Client IP address, user-agent string, session tokens, login attempt timestamps, and high-privilege action logs (void transactions, journal edits, permission updates).
4. **Accounting & POS Data:** Point of sale receipts, tax invoices, customer balance histories, and general ledger journal entries.

---

## 4. Legal Basis for Processing

We process personal data only when permitted by Bahrain PDPL:
1. **Contractual Performance:** To provide POS checkout, accounting ledger maintenance, document printing, and user authentication.
2. **Legal & Statutory Obligation:** To comply with NBR tax laws, the Bahrain Commercial Companies Law, and mandatory 10-year accounting record retention requirements.
3. **Legitimate Security Interests:** To protect multi-tenant boundaries, detect unauthorized access, prevent fraud, and maintain operational stability.

---

## 5. Multi-Tenant Data Isolation & Security

1. **Logical Isolation:** All database tables enforce strict multi-tenant boundary checks (`companyId` indexing). No cross-tenant data access is permitted.
2. **Cryptographic Protection:** Passwords and MFA secrets are hashed and encrypted at rest. Data in transit is secured with TLS 1.3.
3. **Local-First SQLite Storage:** Operational desktop caching utilizes encrypted local storage with background synchronization over authenticated APIs.

---

## 6. Retention Periods

1. **Accounting Records:** Preserved for a minimum statutory period of **10 years** as mandated by Bahrain VAT Law.
2. **Audit & Terms Acceptance Logs:** Retained indefinitely as immutable proof of legal compliance and identity attribution.
3. **Account Closure:** Upon subscription termination, tenant operational caches are removed from local devices, and archived backups are retained only to the extent required by Bahrain law.

---

## 7. Data Subject Rights under Bahrain PDPL

Subscribers and users possess rights under Bahrain PDPL, including:
- Right to access personal data held by Apex.
- Right to rectification of inaccurate information.
- Right to object to processing where applicable.
- Right to lodge a complaint with the Bahrain Personal Data Protection Authority (PDPA).

To exercise these rights, contact `privacy@apex-pos.com` or your designated account administrator.
