FROM node:22-alpine

WORKDIR /app
ENV NODE_ENV=production

COPY index.html styles.css app.js server.mjs ./
RUN chown -R node:node /app

USER node
EXPOSE 8080

CMD ["node", "server.mjs"]
