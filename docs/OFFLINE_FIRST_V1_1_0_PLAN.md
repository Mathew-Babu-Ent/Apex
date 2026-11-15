# Implementation Plan — Apex V1.1.0: The Offline-First Engine (Option C)

## Goal Description
Apex Financial OS & POS is evolving from a cloud-tethered desktop application into a **Local-First, 100% Offline-Capable Business OS (V1.1.0)**. 

### Core Problems Solved
1. **Elimination of the 30–50s Cold Start:** The desktop app will no longer depend on remote serverless wakeups (Render/Neon free spin-downs). All daily actions (POS sales, receipt printing, inventory counts, expense recording) execute instantly on the laptop's local SSD in **1 to 2 milliseconds**.
2. **Zero-Lag Retail POS:** Speed-of-light WAN transit delays (Bahrain to Europe undersea cables) are removed from the cashier's critical checkout path. Scanning items, changing quantities, taking Cash/Card payments, and generating PDF receipts happen at 60–120 FPS natively.
3. **100% Offline Resilience:** If the store’s Wi-Fi drops, the ISP goes down, or the cloud provider experiences maintenance, the business continues operating without interruption.
4. **Cloud Decoupling via Custom Domain:** Moving the backend to a dedicated custom domain (`api.yourdomain.com`) prevents customer lock-in and allows seamless cloud server upgrades (from Render to Railway or a dedicated Middle East VPS) with zero downtime and zero customer desktop reinstalls.

---

## High-Level System Architecture

```mermaid
flowchart TD
    subgraph Local_Desktop ["Cashier Laptop (Windows Native Apex.exe)"]
        UI["Flutter UI Layer (POS / Inventory / Expenses)"]
        LocalDB[("Local SQLite Database (SSD)\n• Products\n• Categories\n• Sales & Invoices\n• Journal Entries\n• Customers & Tabs")]
        Outbox[("Local sync_outbox Table\n(Pending Transaction Queue)")]
        SyncWorker["Background Sync Worker\n(Tick every 15s / on Network Up)"]
        
        UI -->|"Writes in 0.002s (Instant)"| LocalDB
        LocalDB -->|"Atomic Transaction"| Outbox
        SyncWorker -->|"Reads Unsynced Batches"| Outbox
    end

    subgraph Network_Boundary ["Internet / Custom Domain DNS"]
        Domain["https://api.yourdomain.com\n(Cloudflare SSL Proxy)"]
    end

    subgraph Cloud_Backend ["Cloud Infrastructure (Fastify + PostgreSQL)"]
        API["Fastify REST API\n(/api/v1/sync/push & /pull)"]
        CloudDB[("PostgreSQL Multi-Tenant Database\n(Central Backup & Web Control Room)")]
        AdminWeb["Cloudflare Pages Admin Web Panel\n(Owner Remote Monitoring)"]
        
        API --> CloudDB
        AdminWeb --> API
    end

    SyncWorker -.->|"Batched POST /sync/push\n(When Online)"| Domain
    Domain -.-> API
    API -.->|"Returns Server State Updates"| SyncWorker
    SyncWorker -.->|"Updates Local Tables"| LocalDB
```

---

## Two-Stage Execution Roadmap

### Stage 1: Stabilize Core Features & Apply Bug Fixes (V1.0.4 -> V1.0.10)
- [ ] Complete testing and hardening for the remaining modules:
  - **Purchases & Vendor Bills** (`modules/purchases/`)
  - **Staff Management & Custom RBAC** (`modules/management/members/`)
  - **Audit & Activity Logs** (`modules/activity_logs/`)
  - **Analytics & Owner Dashboard** (`modules/dashboard/`)
- [ ] Implement Terms & Conditions popup agreement on first login.
- [ ] Set up custom API domain DNS.

### Stage 2: Deploy The Offline-First Engine (V1.1.0)
- [ ] Implement SQLite FFI schema and migrations in `frontend/`.
- [ ] Build `sync_outbox` transactional queue and local repositories.
- [ ] Build background `SyncEngine` with auto-reconnection triggers.
- [ ] Implement backend `POST /api/v1/sync/push` and `GET /api/v1/sync/pull`.
- [ ] Add 4-digit offline cashier PIN authentication.
- [ ] Tag and publish signed Windows release **`v1.1.0`**.
