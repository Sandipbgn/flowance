# Pinned base (never "latest"): bump deliberately and re-run `npm audit` + the e2e suite.
ARG NODE_IMAGE=node:24-alpine3.22

FROM ${NODE_IMAGE} AS builder
# Compilers only exist in this stage (native modules fall back to a source build here); the runner has none.
RUN apk add --no-cache build-base python3
WORKDIR /app
COPY package*.json ./
RUN npm ci
COPY . .
RUN npm run build

FROM ${NODE_IMAGE} AS runner
ENV NODE_ENV=production PORT=3000
WORKDIR /app
COPY --from=builder /app/package*.json ./
COPY --from=builder /app/node_modules ./node_modules
RUN npm prune --omit=dev && npm cache clean --force
COPY --from=builder /app/dist ./dist
EXPOSE 3000
# Unprivileged user that ships with the node image; the app writes nothing to disk (compose mounts the fs read-only).
USER node
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
  CMD node -e "fetch('http://127.0.0.1:'+(process.env.PORT||3000)+'/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"
# Attachment bytes: a named volume mounted here inherits this owner on first use (the root fs is read-only).
RUN mkdir -p /data/uploads && chown node:node /data/uploads
CMD ["node", "dist/main.js"]
