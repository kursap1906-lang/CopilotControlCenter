FROM node:24-bookworm-slim AS build

RUN apt-get update \
  && apt-get install -y --no-install-recommends fonts-dejavu-core fonts-liberation openssl poppler-utils \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY package.json package-lock.json ./
RUN npm ci --ignore-scripts

COPY --chown=node:node prisma ./prisma
COPY prisma.config.ts tsconfig.json ./
ENV DATABASE_URL=postgresql://build:build@127.0.0.1:5432/build
RUN npm run db:generate

COPY src ./src
COPY mobile/assets/community_publication_rules.json ./mobile/assets/community_publication_rules.json
COPY mobile/web/notification-bridge.js ./mobile/web/notification-bridge.js
RUN npm exec -- tsc --noEmit

FROM node:24-bookworm-slim AS production-deps

WORKDIR /app

COPY package.json package-lock.json ./
RUN npm ci --omit=dev --ignore-scripts

FROM node:24-bookworm-slim AS runtime

RUN apt-get update \
  && apt-get install -y --no-install-recommends ca-certificates fonts-dejavu-core fonts-liberation openssl poppler-utils \
  && rm -rf /var/lib/apt/lists/*

ENV NODE_ENV=production
ENV HOST=0.0.0.0
ENV PORT=3000
ENV NODE_OPTIONS=--experimental-strip-types

WORKDIR /app

COPY --from=production-deps --chown=node:node /app/node_modules ./node_modules
COPY --from=build --chown=node:node /app/src ./src
COPY --from=build --chown=node:node /app/mobile/assets/community_publication_rules.json ./mobile/assets/community_publication_rules.json
COPY --from=build --chown=node:node /app/package.json ./package.json
COPY --chown=node:node prisma/schema.prisma ./prisma/schema.prisma
COPY --chown=node:node mobile/build/web ./web

USER node
EXPOSE 3000
HEALTHCHECK --interval=30s --timeout=5s --start-period=15s --retries=3 \
  CMD node -e "fetch('http://127.0.0.1:3000/health/ready').then(response => process.exit(response.ok ? 0 : 1)).catch(() => process.exit(1))"

CMD ["node", "src/server.ts"]