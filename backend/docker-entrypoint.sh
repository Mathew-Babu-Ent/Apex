#!/bin/sh
set -eu

# Fallback Prisma directUrl to DATABASE_URL for single-endpoint Postgres deployments (e.g., local Docker or Railway)
export DATABASE_URL_UNPOOLED="${DATABASE_URL_UNPOOLED:-${DATABASE_URL:-}}"

# Apply pending Prisma migrations safely before serving traffic (idempotent on restarts)
npx prisma migrate deploy

# Optional automatic Super-Admin bootstrap on first cloud boot when password env is provided
if [ -n "${PLATFORM_ADMIN_PASSWORD:-}" ]; then
  node prisma/seed-admin.mjs --if-missing
fi

# Start Fastify HTTP server
exec node dist/server.js
