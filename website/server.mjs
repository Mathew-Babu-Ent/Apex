// Lightweight zero-dependency static server + runtime config injector for Apex Public Website
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const PORT = parseInt(process.env.PORT || '8080', 10);

const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.webp': 'image/webp',
  '.ico': 'image/x-icon',
};

const SECURITY_HEADERS = {
  'X-Frame-Options': 'DENY',
  'X-Content-Type-Options': 'nosniff',
  'Referrer-Policy': 'strict-origin-when-cross-origin',
};

const runtimeConfig = {
  apiBaseUrl: (process.env.APEX_API_BASE_URL || '').trim(),
  webAppUrl: (process.env.APEX_WEB_APP_URL || '').trim(),
  defaultDownloadUrl: (process.env.APEX_DOWNLOADS_URL || '').trim(),
  whatsappNumber: (process.env.APEX_WHATSAPP_NUMBER || '').trim(),
};

const server = http.createServer((req, res) => {
  const rawUrl = (req.url || '/').split('?')[0];

  if (rawUrl === '/health') {
    res.writeHead(200, { 'Content-Type': 'application/json', ...SECURITY_HEADERS });
    res.end(JSON.stringify({ status: 'ok', service: 'apex-website' }));
    return;
  }

  if (rawUrl === '/config.js') {
    res.writeHead(200, {
      'Content-Type': 'application/javascript; charset=utf-8',
      'Cache-Control': 'no-cache',
      ...SECURITY_HEADERS,
    });
    res.end(`window.APEX_SITE_CONFIG = ${JSON.stringify(runtimeConfig)};\n`);
    return;
  }

  const safeRel = path.normalize(rawUrl).replace(/^(\.\.[/\\])+/, '');
  let target = path.join(__dirname, safeRel === '/' || safeRel === '\\' ? 'index.html' : safeRel);

  // Prevent exposing Dockerfile/server source
  const allowedStatic = new Set(['index.html', 'styles.css', 'app.js']);
  const basename = path.basename(target);
  if (!target.startsWith(__dirname) || !allowedStatic.has(basename) || !fs.existsSync(target)) {
    target = path.join(__dirname, 'index.html');
  }

  const ext = path.extname(target).toLowerCase();
  res.writeHead(200, {
    'Content-Type': MIME[ext] || 'application/octet-stream',
    'Cache-Control': ext === '.html' ? 'no-cache' : 'public, max-age=3600',
    ...SECURITY_HEADERS,
  });
  fs.createReadStream(target).pipe(res);
});

server.listen(PORT, '0.0.0.0', () => {
  console.log(`Apex Public Website listening on 0.0.0.0:${PORT}`);
});
