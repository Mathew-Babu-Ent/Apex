# Apex Financial OS & POS — Incident Response Runbook

**Framework Alignment:** NIST SP 800-61 Rev. 3 (*Computer Security Incident Handling Guide*), NIST CSF 2.0 (`DETECT`, `RESPOND`, `RECOVER`), and Kingdom of Bahrain Personal Data Protection Law (Law No. 30 of 2018 — PDPL).  
**Applies To:** Production API (`backend/`), Neon PostgreSQL, Redis Rate Limiter & Queue (`outbox.worker`), Admin Control Room (`admin-panel/`), and Desktop Clients (`frontend/`).

---

## 1. Incident Classification & Severity Matrix

| Severity | Description | SLA (Triage -> Contain) | Examples in Apex |
|---|---|---|---|
| **SEV-1 (Critical)** | Active data breach, cross-tenant exposure, compromised signing/JWT secret, or unrecoverable financial corruption | **15 min / 1 hr** | Suspected `companyId` isolation leak, leaked `JWT_SECRET`, `ADMIN_JWT_SECRET`, or `APEX_RELEASE_PRIVATE_KEY`, unauthorized GL alteration |
| **SEV-2 (High)** | Compromised tenant account, brute-force/credential stuffing bypass, or availability loss on POS/Accounting endpoints | **30 min / 4 hrs** | Compromised company Owner login or TOTP secret, sustained DoS/429 flood, Neon/Redis outage |
| **SEV-3 (Medium)** | Single-tenant misconfiguration, isolated failed sync batch, or high/critical advisory in unused dependency | **4 hrs / 24 hrs** | Compromised Cashier device, suspicious `LOGIN_FAILED` / `MFA_VERIFICATION_FAILED` spike |
| **SEV-4 (Low)** | Reconnaissance noise, expired client warnings (`426`), or minor informational issue | **1 business day** | Repeated automated scanner 404s |

---

## 2. Identification & Triage (`DETECT`)

1. **Inspect Security Telemetry:**
   - Query Neon `audit_logs` for anomalous bursts:
     - `LOGIN_FAILED` / `MFA_VERIFICATION_FAILED` spikes per `user_id` or `company_id`
     - `TENANT_STATUS_UPDATED`, `COMPANY_SETTINGS_UPDATED`, `ROLE_PERMISSIONS_UPDATED`
     - `JOURNAL_REVERSED` or `BANK_RECONCILIATION_COMPLETED` outside business hours
   - Query `journal_edit_audits` and `terms_acceptance_logs` for attribution (`userId`, `ipAddress`, `userAgent`, `timestamp`).
   - Collect structured Pino HTTP logs (`reqId`, `statusCode`, `responseTime`, source IP) from hosting logs.
2. **Preserve Forensic Evidence:**
   - Snapshot affected Neon branch via `neon branches create` (Point-In-Time Restore) **before** running any destructive cleanup.
   - Export immutable `audit_logs` and API logs for the incident window into restricted read-only incident storage.

---

## 3. Containment & Eradication (`RESPOND`)

### Playbook A — Compromised Tenant Workspace or User Account
1. **Immediate Tenant Quarantine (Zero-Grace Block):**
   ```bash
   curl -X PATCH "$APEX_API_URL/api/v1/admin/tenants/<companyId>/status" \
     -H "x-admin-api-key: $ADMIN_API_KEY" \
     -H "Content-Type: application/json" \
     -d '{"status":"SUSPENDED","reason":"IR containment: SEV-1 ticket"}'
   ```
   - `authenticate()` and `AuthService.login()` immediately enforce `403 COMPANY_SUSPENDED` for all active JWTs and new logins in that tenant.
2. **Individual Member Revocation:**
   - Set affected `CompanyMembership.status = 'SUSPENDED'` or expire JIT `expiresAt` immediately (`authenticate()` checks DB state per request).
3. **Require TOTP MFA Re-Enrollment:**
   - Rotate `isMfaEnabled = false, mfaSecret = null` only via emergency SQL with documented ticket, then compel `/mfa/setup` -> `/mfa/verify` on next login.

### Playbook B — Compromised JWT, Admin, or Release Signing Secret
1. **JWT Secret Rotation:**
   - Rotate `JWT_SECRET` (tenant user sessions) and/or `ADMIN_JWT_SECRET` + `ADMIN_API_KEY` (Super-Admin sessions) in Render/Cloudflare/Vercel secrets immediately. All existing tokens are instantaneously invalidated (`401`).
   - Confirm `NODE_ENV=production` is set so `resolveJwtSecret()` and `resolveAdminJwtSecret()` remain fail-closed (`>= 32` chars, domain-separated).
2. **Ed25519 Release Signing Key Compromise (`APEX_RELEASE_PRIVATE_KEY`):**
   - Deactivate compromised release rows via `PATCH /api/v1/admin/releases/:id/status` (`isActive: false`).
   - Generate a new Ed25519 keypair (`node scripts/sign-release.mjs --keygen`), rebuild Windows installer with the new public key (`APEX_RELEASE_PUBLIC_KEY`), sign with `--severity CRITICAL --grace-hours 0` (`enforceCriticalClientLock` -> HTTP `426 CLIENT_UPDATE_REQUIRED`).

### Playbook C — Denial of Service / Credential Stuffing
1. Ensure `REDIS_URL` is configured so `createRateLimiter()` enforces atomic cross-replica limits across `/auth/login`, `/auth/refresh`, `/auth/mfa/*`, `/members/accept-invite`, `/admin/*`, and `/sync/*`.
2. Tighten CDN/WAF rules at Cloudflare edge and temporarily lower `maxRequests` window if targeted.

---

## 4. Recovery & Integrity Verification (`RECOVER`)

1. **Financial Ledger Verification (Mandatory Prior to Re-Opening Service):**
   - Run Trial Balance verification (`GET /api/v1/accounting/reports/trial-balance`) across restored companies to prove `sum(Debit) === sum(Credit)` (`BHDDecimal` 3 decimals, `diff === 0.000`).
   - Verify no `COMPLETED` `bank_reconciliations` or `POSTED` invoices/credit notes were tampered with; if unauthorized entries occurred, execute GAAP/IFRS compensating `JournalService.reverseEntry` reversals rather than deleting ledger rows.
2. **Desktop Offline Queue Recovery:**
   - Trigger client re-sync (`POST /api/v1/sync/push` + `GET /api/v1/sync/pull`) once verified. Idempotency keys (`idempotency_records`) guarantee zero duplicate ledger postings.

---

## 5. Legal Notification & Post-Incident Review

- **Bahrain PDPL Notification:** Assess whether personal data (`customers`, `users`, `suppliers`, `terms_acceptance_logs`) was accessed without authorization and escalate to Legal Counsel for PDPL Authority notification within **72 hours** where legally mandated.
- **Post-Mortem (Within 5 Business Days):** Document root cause, timeline, STRIDE/DREAD score, and permanent regression tests added to `backend/tests/integration/security-hardening.test.ts`.
