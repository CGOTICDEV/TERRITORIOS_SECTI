FROM mcr.microsoft.com/playwright:v1.62.1-noble

WORKDIR /app

ENV NODE_ENV=production \
    PORT=3000 \
    FRONTEND_BASE_URL=http://web/territorios \
    PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD=1 \
    NODE_OPTIONS=--max-old-space-size=512

COPY package*.json ./

RUN npm ci --omit=dev --ignore-scripts

COPY server.js captureReports.mjs ./

RUN chmod 755 /app && chmod 644 /app/server.js /app/captureReports.mjs

USER pwuser

EXPOSE 3000

CMD ["node", "server.js"]