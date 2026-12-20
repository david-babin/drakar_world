# drakar world — production image (Coolify: "Dockerfile" build pack)

# ---- build: bundles and minifies the site (public/) and the server (bin/backend.js) ----
FROM node:22-slim AS build
WORKDIR /src
COPY package.json package-lock.json ./
RUN npm ci --no-audit --no-fund
# sources, Earth data and .git when the context has it (the commit shown on the page is read from it;
# SOURCE_COMMIT, passed by Coolify, takes precedence) — see .dockerignore
COPY . .
RUN test -f brand/js/lang.js \
      || { echo "brand/ is empty: the drakar_brand submodule was not fetched" >&2; exit 1; }
ARG SOURCE_COMMIT
ENV SOURCE_COMMIT=$SOURCE_COMMIT
RUN npm run build

# ---- runtime: node alone on Alpine (node:sqlite and WebSocket are built into Node 22) ----
FROM node:22-alpine
# Upgrade the Alpine packages first: the base image may be older than the
# latest security fixes of its release (the weekly rebuild refreshes them).
# The server needs node only: npm, npx, corepack and yarn come with the image
# and carry vulnerabilities of their own (Trivy, drakar status), so they go.
RUN apk upgrade --no-cache \
 && rm -rf /usr/local/lib/node_modules /usr/local/bin/npm /usr/local/bin/npx \
      /usr/local/bin/corepack /usr/local/bin/yarn /usr/local/bin/yarnpkg /opt/yarn-* \
 && mkdir -p /app/data && chown node:node /app/data
ENV NODE_ENV=production \
    PORT=8787 \
    DB=/app/data/world.db
WORKDIR /app

# Database folder: mount it as a persistent volume (/app/data) in Coolify.
# Created above with the right owner (node, uid 1000, as in the former Debian
# image) so that a fresh volume inherits the permissions.
# A legacy /app/data/monde.db is adopted (renamed to world.db) on startup.
COPY --chown=node:node package.json ./
COPY --from=build --chown=node:node /src/bin ./bin
COPY --from=build --chown=node:node /src/public ./public

USER node
EXPOSE 8787
# Healthy when the server answers /healthz (Node's own fetch: no curl needed).
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
  CMD ["node", "-e", "fetch('http://127.0.0.1:8787/healthz').then(r => process.exit(r.ok ? 0 : 1), () => process.exit(1))"]

# node as PID 1 (not npm): it receives SIGTERM directly and saves the world before stopping.
CMD ["node", "--no-warnings", "bin/backend.js"]
