FROM node:22-alpine
WORKDIR /usr/src/app
COPY package.json ./
COPY server.js app.js db.js security.js ai_dataset.js schema.sql ./
COPY admin ./admin
RUN mkdir -p data && chown -R node:node /usr/src/app
USER node
EXPOSE 3000
CMD ["node", "server.js"]
