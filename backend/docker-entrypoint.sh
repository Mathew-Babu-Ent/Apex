#!/bin/sh
set -eu

# Apply pending Prisma migrations safely before serving traffic (idempotent on restarts)
npx prisma migrate deploy

# Optional automatic Super-Admin bootstrap on first cloud boot when password env is provided
if [ -n "${PLATFORM_ADMIN_PASSWORD:-}" ]; then
  node prisma/seed-admin.mjs --if-missing
fi

# Start Fastify HTTP server
exec node dist/server.js
