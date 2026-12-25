FROM node:22-alpine

ENV NODE_ENV=production
WORKDIR /app

COPY package.json package-lock.json ./
RUN npm ci --omit=dev --no-audit --no-fund && npm cache clean --force

COPY index.mjs core.mjs completions.mjs postgres_quota.mjs postgres_pool_errors.mjs \
     oracle_sessions.mjs oracle_device_sessions.mjs oracle_pairing.mjs oracle_pairing_rate.mjs \
     oracle_pairing_http.mjs oracle_provision.mjs \
     google_oidc.mjs client_identity.mjs \
     oracle_google_oidc_accounts.mjs \
     unified_backup.mjs \
     oracle_conversation_store.mjs \
     accounts_index.mjs oracle_account_api.mjs oracle_account_store.mjs ./

# Source files arrive from Git with restrictive modes on some server checkouts.
# Keep runtime files readable by the non-root Node user without granting writes.
RUN chmod -R a+rX /app

USER 1000:1000
EXPOSE 8096
CMD ["node", "index.mjs"]
