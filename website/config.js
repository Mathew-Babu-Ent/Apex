// Static host fallback configuration (overridden dynamically by website/server.mjs or Cloudflare build env)
window.APEX_SITE_CONFIG = window.APEX_SITE_CONFIG || {
  apiBaseUrl: '',
  webAppUrl: '',
  defaultDownloadUrl: '',
  whatsappNumber: '',
};
