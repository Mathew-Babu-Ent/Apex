# Apex V1 Deployment Architecture & Plan B Decision Record

**Status:** Approved & Active  
**Chosen Strategy:** **Plan B — Smart Hybrid Deployment** (`Cloudflare Pages + Neon PostgreSQL + Render -> Optional Phase 2 Railway Backend`)  
**Scope:** Covers source hosting, CI/CD Windows installer builds, public downloads, cloud runtime hosting, and customer scaling from **Phase 0 (Demo)** through **Phase 3 (100+ Shops)**.

---

## 1. Executive Summary: Why We Chose Plan B

When launching **Apex Financial OS & POS V1**, keeping infrastructure costs at zero during demos and early testing—without sacrificing instant retail speed once paying shops join—requires separating **static assets** (which never need a 24/7 paid container) from **stateful compute & storage** (the Fastify REST API and PostgreSQL database).

**Plan B delivers three concrete wins:**
1. **`$0` Forever Static Websites:** `website/` (public landing page & download portal) and `admin-panel/` (Super-Admin Boss Control Room) deploy onto **Cloudflare Pages (`$0/month`)**, which permits commercial usage and provides unlimited static bandwidth.
2. **Unlimited-Time `$0` Live Demos (No 30-Day Database Wipe):** Using **Neon PostgreSQL Free (`$0`, `1 GB`)** paired with **Render Web Service Free (`$0`)** removes the 30-day database expiration (unlike Render Postgres) and avoids Railway's 30-day `$5` trial cutoff while onboarding initial demo shops.
3. **One-Click Scale When Revenue Begins:** The day Customer #1 subscribes or purchases V1, flipping Render Backend from **Free (`$0`) -> Starter (`$7/mo`, `~2.6 BHD/mo`)** eliminates the 15-minute idle spin-down with **zero code changes, zero URL changes, and zero customer app reinstalls**.

---

## 2. Hosting Options Evaluated (Phase 0 -> Phase 3)

| Phase | Option A: 100% Free Stack *(Cloudflare + Neon Free + Render Free)* | Option B: **Smart Hybrid *(Chosen Plan)*** | Option C: All-in-One Railway *(Postgres + Backend + Websites in 1 Project)* |
|---|---|---|---|
| **Phase 0: Demo** *(0 paying shops)* | **`$0` (`0.000 BHD`)** forever. 15-min idle nap (`30–60s` first wakeup). | **`$0` (`0.000 BHD`)** on Render Free + Neon Free *(pre-warm 60s before live shop demos)*. | **`$0` for 30 days** (`$5` trial credit, then drops to `$1/mo` & stops containers when exhausted). |
| **Phase 1: 1 Shop** | **`$0`**, but unusable for real cashiers due to `30–60s` naps after 15 quiet mins. | **`$7/mo` (`~2.6 BHD/mo`)**: Upgrade **only** Render Backend to Starter (`$7/mo`). Neon DB & Cloudflare websites remain `$0`. Zero naps! | **`~$6–$12/mo` (`~2.3–4.5 BHD/mo`)** (`$5` Hobby base credit + 24/7 Postgres/Node usage). |
| **Phase 2: 50 Shops** *(Est.)* | **Fails**: Exhausts Neon Free `100 CU-hr` limit and Render Free shared memory. | **`~$20–$45/mo` (`~8–17 BHD/mo`)** est. on Neon Launch + scaled backend, **or move Backend + DB to Railway** (~`$15–$35/mo` est.) while keeping Cloudflare Pages `$0`. | **`~$15–$35/mo` (`~6–13 BHD/mo`)** est. (Railway per-second RAM/CPU sharing across Postgres + Node). |
| **Phase 3: 100 Shops** *(Est.)* | **Unsupported** on free tiers. | **`~$45–$85/mo` (`~17–32 BHD/mo`)** est. on Neon/Render, **or `~$30–$65/mo` (`~11–25 BHD/mo`)** est. keeping DB + API on Railway + Cloudflare `$0`. | **`~$30–$65/mo` (`~11–25 BHD/mo`)** est. on single Railway project. |

*Note: Multi-customer Phase 2/3 estimates reflect Neon Launch rates (`$0.106/active CU-hour`, `$0.35/GB-month`), Render Starter (`$7/mo` for `0.5 CPU / 512 MB RAM`), and Railway Hobby (`$5/mo` base + `~$10/GB` RAM / `~$20/vCPU`).*

### Why Not Pure Option A or Pure Option C Today?
- **Why not pure Option A forever?** Real cashiers cannot wait `30–60` seconds for a sleeping server mid-shift, and Neon Free's `100 CU-hours/month` pool cannot support dozens of daily multi-shift shops.
- **Why not pure Option C from Day 0?** Moving `website/` and `admin-panel/` into paid Railway containers wastes monthly usage budget on static files that **Cloudflare Pages serves free forever**, and Railway's `$5` trial stops after `30` days if landing Customer #1 takes longer than a month.
- **When we upgrade Plan B -> "Plan B.5" (Railway for Backend + DB Only):** Do **not** migrate early (`1–15` shops). Only move **`backend/` + `PostgreSQL` (+ `Redis`)** to Railway (`backend/railway.json` is already pre-configured!) around **20–50 active shops**, if Neon pay-as-you-go compute exceeds `~$20–$25/mo`, or when enabling background Redis workers (`OutboxWorker`). Keep `website/` + `admin-panel/` on Cloudflare Pages permanently.

---

## 3. Complete Plan B System Architecture

1. **Private Source Vault (`apex` on GitHub):** Stores all source code cleanly under `.gitignore` (no `.env`, `*.pem`, or `*.key` files committed).
2. **Public Installer Host (`apex-downloads` on GitHub):** Empty **Public** repo storing only compiled Windows installers (`ApexSetup-<ver>.exe`) and signed `manifest.json` files so shop laptops download updates freely without GitHub login prompts.
3. **Cloudflare Pages (`$0/mo`):**
   - `admin-panel/` (`vite build` -> `dist/`) backed by `VITE_API_BASE_URL`
   - `website/` (`index.html`, `styles.css`, `app.js`, build-generated `config.js`) querying `/api/v1/releases/latest` for live version + SHA-256 download links
4. **Render (`backend/` via `backend/Dockerfile`):**
   - Runs [`backend/docker-entrypoint.sh`](../backend/docker-entrypoint.sh) on every boot: executes `npx prisma migrate deploy` (all `34` tables + `accounting_invariant_trigger`), runs `node prisma/seed-admin.mjs --if-missing` if `PLATFORM_ADMIN_PASSWORD` is configured, and starts Fastify on `$PORT` (`0.0.0.0`).
5. **Neon (`PostgreSQL`):** Stores all multi-tenant BHD accounting ledgers (`ROUND_HALF_UP` 3 decimals), RBAC, POS sessions, `PlatformAdmin`, and `AppRelease` records.
6. **GitHub Actions (`.github/workflows/ci-release.yml`):**
   - On every push/PR: verifies `backend` (`tsc` + Vitest), `admin-panel` (`vite build` + `oxlint`), deduplicated `web-testing` tests, and `frontend` (`flutter analyze --no-fatal-infos` + `flutter test`).
   - On version tag (`v*.*.*`) or manual **Run workflow**: compiles `Apex.exe` (`--dart-define=APEX_API_BASE_URL` & `APEX_RELEASE_PUBLIC_KEY`), packs `ApexSetup-<ver>.exe` with Inno Setup 6 (`installer/apex.iss`), hashes (`SHA-256`) and signs via `scripts/sign-release.mjs` (`Ed25519`), publishes installer + `manifest.json` publicly to `vars.APEX_DOWNLOADS_REPO`, and registers the release in PostgreSQL.

---

## 4. Step-by-Step Plan B Deployment Checklist

### Phase 0: Go Live for `$0`

1. **Generate Signing Keypair & Backend Secrets (Run once locally in repo root):**
   ```powershell
   node scripts/sign-release.mjs --keygen
   node -e "const c=require('crypto'); console.log('JWT_SECRET=' + c.randomBytes(32).toString('hex')); console.log('ADMIN_JWT_SECRET=' + c.randomBytes(32).toString('hex')); console.log('ADMIN_API_KEY=' + c.randomBytes(24).toString('hex'));"
   ```
2. **Create Public Downloads Repo & Upload Token:**
   - On GitHub, create **Public** repo `apex-downloads` with **`Add a README file`** checked.
   - Generate a Fine-Grained Personal Access Token scoped **only** to `apex-downloads` with `Contents: Read and write` (`90 days` or `1 year` expiration).
3. **Provision Neon PostgreSQL (`$0`):**
   - Create project `apex-v1` on `neon.tech` and copy both its pooled (`-pooler`) `?sslmode=require` connection string (`DATABASE_URL`) and direct unpooled `?sslmode=require` connection string (`DATABASE_URL_UNPOOLED` for Prisma Migrate).
4. **Provision Render Backend (`$0` Free Tier):**
   - Connect private `apex` repo -> **Root Directory:** `backend` -> **Runtime:** `Docker`.
   - Set environment variables: `NODE_ENV=production`, `DATABASE_URL` (Neon pooled), `DATABASE_URL_UNPOOLED` (Neon direct), `JWT_SECRET`, `ADMIN_JWT_SECRET`, `ADMIN_API_KEY`, `APEX_RELEASE_PRIVATE_KEY`, `PLATFORM_ADMIN_EMAIL`, `PLATFORM_ADMIN_PASSWORD` (`12+` chars), `PLATFORM_ADMIN_NAME`.
   - Confirm `https://<backend>.onrender.com/health` returns `"status":"ok"` and `"database":{"status":"connected"}`.
5. **Deploy Websites on Cloudflare Pages (`$0` Forever):**
   - **Admin Panel:** Root `admin-panel` | Build `npm run build` | Output `dist` | Env `VITE_API_BASE_URL=https://<backend>.onrender.com`.
   - **Landing Page:** Root `website` | Build:
     ```sh
     node -e "require('fs').writeFileSync('config.js','window.APEX_SITE_CONFIG='+JSON.stringify({apiBaseUrl:process.env.APEX_API_BASE_URL||'',webAppUrl:process.env.APEX_WEB_APP_URL||'',defaultDownloadUrl:process.env.APEX_DOWNLOADS_URL||''})+';')"
     ```
     Output `.` | Env `APEX_API_BASE_URL=https://<backend>.onrender.com`.
6. **Lock Security & CORS:**
   - Set `CORS_ORIGIN=https://<admin>.pages.dev,https://<website>.pages.dev` on Render.
   - Sign into the deployed Admin Panel -> Settings -> scan TOTP QR code to activate 2FA.
7. **Set GitHub Actions Variables/Secrets & Ship `v1.0.0`:**
   - Variable: `APEX_DOWNLOADS_REPO=<username>/apex-downloads`
   - Secrets: `APEX_DOWNLOADS_TOKEN`, `APEX_API_BASE_URL`, `APEX_RELEASE_PUBLIC_KEY`, `APEX_RELEASE_PRIVATE_KEY`, `APEX_ADMIN_API_KEY`.
   - Run **Actions -> Apex CI & Signed Windows V1 Release Pipeline -> Run workflow (`1.0.0`, `OPTIONAL`)**.

### Phase 1 (`1+` Paying Customer): Eliminate Sleep Delay
- Open Render -> `apex-backend` -> change Instance Type from **Free (`$0`)** to **Starter (`$7/mo`)**. Exact same URL, database, and clients—zero reinstall required.
- *Recommendation before real multi-shop rollout:* Attach a custom API domain (`api.yourdomain.com`, `~$11–$19/yr`) so future Phase 2/3 backend migrations require zero app updates on customer laptops.

### Phase 2 (`20–50+` Shops): Optional Backend + DB Move to Railway
- Keep `website/` and `admin-panel/` on Cloudflare Pages (`$0`).
- Spin up Postgres + `backend/` (`backend/railway.json`) on Railway, migrate Neon data via `pg_dump` / `pg_restore`, and repoint DNS (`api.yourdomain.com`) or release a `v1.x.0` update pointing to the Railway API URL.

---

## 5. Additional Pre-V1 & Pricing Notes

- **Version Naming (SemVer + Urgency Stickers):** Releases follow `vMAJOR.MINOR.PATCH` (`v1.0.0` -> `v1.0.1` patches, `v1.1.0` new features, `v2.0.0` major upgrades). Include `[CRITICAL]` in commit messages (or select `CRITICAL` in workflow dispatch) to enforce the 72-hour lock countdown without interrupting active POS register shifts.
- **Windows SmartScreen:** Our Ed25519 signature prevents update tampering inside Apex. To also remove Windows' first-run *"Unknown Publisher"* prompt cleanly later, Microsoft Artifact Signing (`~$9.99/mo`) can be added to the Inno Setup installer output in CI.
- **Commercial Pricing Strategy:** Software-pricing models under evaluation include Monthly SaaS (`e.g. BHD/month`), One-Time V1 License + Optional Annual Cloud/Update Pass, or Founding Custom Quotes while onboarding initial Bahrain SMEs.
