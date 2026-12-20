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

# The database folder, created empty with the owner of the server (uid 1000):
# the runtime has no shell to make it.
RUN mkdir -p /out/data && chown 1000:1000 /out/data

# ---- runtime: node alone on a distroless image (node:sqlite and WebSocket are
# built into Node 22). No shell, no package manager, no npm: only Node and the
# few files it needs, so the vulnerability scans (drakar status) see nothing
# but Node itself, which the weekly rebuild keeps on its latest 22.x release.
FROM gcr.io/distroless/nodejs22-debian12
ENV NODE_ENV=production \
    PORT=8787 \
    DB=/app/data/world.db
WORKDIR /app

# Database folder: mount it as a persistent volume (/app/data) in Coolify.
# A fresh volume inherits the owner of this folder (uid 1000, the "node" user
# of the former node image, so that the existing volume stays writable).
# A legacy /app/data/monde.db is adopted (renamed to world.db) on startup.
COPY --from=build /out/data /app/data
COPY --from=build --chown=1000:1000 /src/package.json ./
COPY --from=build --chown=1000:1000 /src/bin ./bin
COPY --from=build --chown=1000:1000 /src/public ./public

USER 1000:1000
EXPOSE 8787
# Healthy when the server answers /healthz (Node's own fetch: the image has no curl).
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
  CMD ["/nodejs/bin/node", "-e", "fetch('http://127.0.0.1:8787/healthz').then(r => process.exit(r.ok ? 0 : 1), () => process.exit(1))"]

# The image's entrypoint is node, as PID 1: it receives SIGTERM directly and
# saves the world before stopping.
CMD ["--no-warnings", "bin/backend.js"]
