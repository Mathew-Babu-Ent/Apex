# Apex Engineering, Clarity & Security Standards

This file defines mandatory engineering rules for every contributor and coding agent editing `c:\Users\MZ\Desktop\Code\Apex`.

---

## 1. Mandatory Security Frameworks

Every new endpoint, schema, state transition, authentication flow, dependency, or UI privilege boundary MUST be evaluated against these frameworks before code is merged:

### A. STRIDE Threat Model
Evaluate each change across all six STRIDE categories:
- **S — Spoofing:** Authentication, JWT verification, TOTP MFA enforcement, API keys, invite redemption identity proof.
- **T — Tampering:** Server-derived amounts/taxes/totals, Zod schema strictness, immutable posted journal entries, system role immutability, foreign-key tenant ownership.
- **R — Repudiation:** Immutable `audit_logs` and balanced `journal_entries` attributed to `request.tenantContext.userId`.
- **I — Information Disclosure:** Multi-tenant `companyId` isolation on all queries/relations, sanitized error responses (no stack traces or secret leaks), CSP/CORS controls.
- **D — Denial of Service:** Rate limiting on public/auth endpoints, bounded pagination (`limit`/`max`), Fastify `bodyLimit`, memory-bounded caches.
- **E — Elevation of Privilege:** RBAC permission guards (`requirePermissions` / `requireAnyPermission`), fail-closed admin auth (`requirePlatformAdmin`), preventing non-Owners or cross-tenant IDs from escalating roles.

### B. DREAD Risk Prioritization (1–10 per factor, Average 1.0–10.0)
Rate every discovered threat across:
- **D**amage potential, **R**eproducibility, **E**xploitability, **A**ffected users, **D**iscoverability.
- Any finding with **DREAD >= 7.0** or **CVSS >= 7.0** MUST be patched before shipping.

### C. CVSS v3.1 Severity Classification
Score findings using CVSS v3.1 Base metrics (`Attack Vector`, `Attack Complexity`, `Privileges Required`, `User Interaction`, `Scope`, `Confidentiality`, `Integrity`, `Availability`):
- **Critical (9.0–10.0):** Immediate blocker; fix and add regression test at once.
- **High (7.0–8.9):** Immediate fix required in the current change set.
- **Medium (4.0–6.9):** Harden systematically during feature work or scheduled patch.
- **Low (0.1–3.9):** Track and resolve during cleanup.

### D. OWASP ASVS / Top 10 Non-Negotiables for Apex
1. **Multi-Tenant Isolation (Broken Access Control):** Never trust `companyId`, `userId`, roles, or permissions from client payloads. Always derive them from verified `request.tenantContext` and verify every foreign key (`customerId`, `productId`, `sessionId`, `saleId`, `supplierId`, `parentId`, `expenseAccountId`, `defaultAccountId`, `roleId`/`roleIds`) belongs to `companyId`.
2. **Fail-Closed Secrets & Admin Auth:** Never ship hardcoded fallback secrets (`JWT_SECRET`) or unauthenticated `/admin/*` endpoints. Require strong environment secrets in production and constant-time key verification (`crypto.timingSafeEqual`).
3. **Strict Transport & Origin Controls:** Never use wildcard CORS (`origin: true`) with `credentials: true` in production; use an explicit `CORS_ORIGIN` allowlist, Helmet headers, `bodyLimit`, and rate limits on auth/invite/admin routes.
4. **MFA & Account Recovery Safety:** Enforce TOTP verification during login when `isMfaEnabled && mfaSecret` are active, and require current TOTP verification before rotating/overwriting an already-active MFA secret. Require credential proof before linking an invitation to an already-registered user.
5. **Financial Integrity:** All BHD currency calculations MUST use `Decimal` / `BHDDecimal` (`ROUND_HALF_UP`, 3 decimals) inside atomic `rawPrisma.$transaction(...)` blocks with `BHDDecimal.assertBalanced`.
6. **Zero Client-Side Trust:** UI checks in Flutter (`MockData.canEditRecord`) or `admin-panel` are UX helpers only; authorization lives exclusively in Fastify `preHandler` guards and service-layer tenant checks.

---

## 2. Code Clarity & Documentation Standard

1. **Readable, Modular Code:** Keep functions small with shallow nesting and early returns; extract shared helpers (such as `assertTenantOwned`) rather than duplicating validation blocks across services.
2. **Explain *Why*, Not *What*:** Give every service/helper a concise docstring and add short comments above security guards, accounting invariants, and non-obvious constraints.
3. **Sync Apex Docs (`docs/apex-docs.html`):** Whenever a screen, backend endpoint, security control, or Prisma model changes, update the corresponding section and line-reference table in `docs/apex-docs.html`.
4. **Verify After Every Edit:** Run `npm run build` and `npm test` in `backend/`, `npm run build` in `admin-panel/`, and `flutter analyze` / `flutter test` in `frontend/` before reporting work complete.
