# Production container for Apex Financial OS & POS Backend API
FROM node:22-alpine AS builder

WORKDIR /app

# OpenSSL required for Prisma engine binary on Alpine
RUN apk add --no-cache openssl

COPY package.json package-lock.json ./
RUN npm ci

COPY prisma ./prisma
RUN npx prisma generate

COPY tsconfig.json ./
COPY src ./src
RUN npm run build

FROM node:22-alpine AS runtime

WORKDIR /app
ENV NODE_ENV=production

RUN apk add --no-cache openssl

COPY package.json package-lock.json ./
# Retain prisma CLI alongside runtime dependencies so docker-entrypoint can run `prisma migrate deploy`
RUN npm ci --omit=dev && npm install --no-save prisma@^6.4.1 && npm cache clean --force

COPY prisma ./prisma
RUN npx prisma generate

COPY --from=builder /app/dist ./dist
COPY docker-entrypoint.sh ./docker-entrypoint.sh
RUN chmod +x ./docker-entrypoint.sh && chown -R node:node /app

USER node
EXPOSE 3000

CMD ["./docker-entrypoint.sh"]
