FROM node:22-alpine
WORKDIR /usr/src/app
COPY package.json ./
COPY server.js app.js db.js security.js schema.sql ./
RUN mkdir -p data && chown -R node:node /usr/src/app
USER node
EXPOSE 3000
CMD ["node", "server.js"]
