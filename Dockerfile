FROM docker.io/library/node:24.24.0-alpine3.24@sha256:0a86784c21bbebb1d901d01fcfb06659da580c0d7e81a712d93e4fa2fb3a89f0 AS build
WORKDIR /usr/src/app
COPY --chown=node:node . .
RUN npm ci
RUN npm run build
ENV NODE_ENV=production
USER node

FROM docker.io/library/node:24.24.0-alpine3.24@sha256:0a86784c21bbebb1d901d01fcfb06659da580c0d7e81a712d93e4fa2fb3a89f0 AS deploy
COPY --chown=node:node --from=build /usr/src/app/node_modules ./node_modules
COPY --chown=node:node --from=build /usr/src/app/dist ./dist
ENV NODE_OPTIONS=--max-old-space-size=2048
CMD [ "node", "dist/main.js" ]
