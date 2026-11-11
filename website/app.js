// Progressive enhancement script for Apex Public Website (no build step required)

if (!Object.hasOwn(HTMLElement.prototype, 'popover')) {
  import('https://unpkg.com/@oddbird/popover-polyfill@latest/dist/popover.min.js').catch(() => {});
}

// 1. Responsive Header Navigation (inline when row fits, popover menu when constrained)
const header = document.getElementById('siteHeader');
const headerInner = header?.querySelector('.header-inner');
const menuList = document.getElementById('site-menu');
let wasOpen = false;
let lastHeaderWidth = 0;

function syncNavigationLayout() {
  if (!header || !headerInner || !menuList) return;
  const currentlyOpen = menuList.matches(':popover-open') || menuList.classList.contains(':popover-open');
  wasOpen = currentlyOpen;

  header.classList.add('is-measuring');
  header.classList.add('is-wide');
  menuList.removeAttribute('popover');

  const fitsInline = headerInner.scrollWidth <= headerInner.clientWidth;

  if (fitsInline) {
    header.classList.add('is-wide');
    menuList.removeAttribute('popover');
    wasOpen = false;
  } else {
    header.classList.remove('is-wide');
    menuList.setAttribute('popover', 'auto');
    if (wasOpen && typeof menuList.showPopover === 'function') {
      try {
        menuList.showPopover();
      } catch (_) {}
    }
  }

  requestAnimationFrame(() => {
    header.classList.remove('is-measuring');
  });
}

if (header && headerInner && menuList) {
  const observer = new ResizeObserver((entries) => {
    const width = entries[0]?.contentRect?.width || header.clientWidth;
    if (header.classList.contains('is-wide') || width > lastHeaderWidth) {
      syncNavigationLayout();
    }
    lastHeaderWidth = width;
  });
  observer.observe(header);
  observer.observe(menuList);
  syncNavigationLayout();

  // Close mobile popover cleanly when an anchor link inside it is tapped
  menuList.addEventListener('click', (ev) => {
    if (ev.target.closest('a') && !header.classList.contains('is-wide')) {
      if (typeof menuList.hidePopover === 'function') {
        try {
          menuList.hidePopover();
        } catch (_) {}
      }
      wasOpen = false;
    }
  });
}

// 2. Fallback scroll reveal when native view-timeline is unavailable and user permits motion
if (
  !CSS.supports('(animation-timeline: view()) and (animation-range: entry)') &&
  window.matchMedia('(prefers-reduced-motion: no-preference)').matches
) {
  const items = document.querySelectorAll('.reveal-item');
  items.forEach((el) => {
    el.style.transition = 'opacity 0.45s ease, translate 0.45s ease';
    el.style.opacity = '0.2';
    el.style.translate = '0 14px';
  });

  const revealObserver = new IntersectionObserver(
    (entries) => {
      for (const entry of entries) {
        if (entry.isIntersecting) {
          entry.target.style.opacity = '1';
          entry.target.style.translate = '0 0';
          revealObserver.unobserve(entry.target);
        }
      }
    },
    { threshold: 0.12 }
  );
  items.forEach((el) => revealObserver.observe(el));
}

// 3. Safe HTTP/HTTPS URL validator & Live Signed Release Loader
function toSafeHttpUrl(rawUrl) {
  try {
    const parsed = new URL(String(rawUrl || '').trim());
    if (parsed.protocol === 'https:' || parsed.protocol === 'http:') {
      return parsed.href;
    }
  } catch (_) {}
  return null;
}

function hydrateSiteConfigAndRelease() {
  const cfg = window.APEX_SITE_CONFIG || {};
  const downloadBtn = document.getElementById('download-btn');
  const downloadLabel = document.getElementById('download-btn-label');
  const metaText = document.getElementById('release-meta-text');
  const webAppBtn = document.getElementById('webapp-btn');
  const copyBtn = document.getElementById('copy-sha-btn');
  const shaDisplay = document.getElementById('release-sha-display');

  const configuredWebUrl = toSafeHttpUrl(cfg.webAppUrl);
  if (configuredWebUrl && webAppBtn) {
    webAppBtn.href = configuredWebUrl;
    webAppBtn.textContent = 'Sign In on Web App';
  }

  const fallbackDl = toSafeHttpUrl(cfg.defaultDownloadUrl);
  if (fallbackDl && downloadBtn) {
    downloadBtn.href = fallbackDl;
  }

  const apiBase = toSafeHttpUrl(cfg.apiBaseUrl);
  if (!apiBase) return;

  const endpoint = `${apiBase.replace(/\/+$/, '')}/api/v1/releases/latest?platform=windows`;
  fetch(endpoint, { headers: { Accept: 'application/json' } })
    .then((res) => (res.ok ? res.json() : null))
    .then((data) => {
      const release = data?.release;
      if (!release) return;

      const safeDl = toSafeHttpUrl(release.downloadUrl);
      if (safeDl && downloadBtn) {
        downloadBtn.href = safeDl;
      }
      if (downloadLabel && release.version) {
        downloadLabel.textContent = `Download v${release.version} for Windows (.exe)`;
      }
      if (metaText && release.version) {
        const sev = release.severity === 'CRITICAL' ? 'Critical Security Release' : 'Signed V1 Installer';
        metaText.textContent = `Windows 10 / 11 (x64) \u2022 Version ${release.version} \u2022 ${sev}`;
      }
      if (release.sha256 && shaDisplay && copyBtn) {
        const cleanSha = String(release.sha256).toLowerCase();
        shaDisplay.textContent = `SHA-256: ${cleanSha}`;
        shaDisplay.hidden = false;
        copyBtn.hidden = false;
        copyBtn.addEventListener('click', () => {
          navigator.clipboard?.writeText(cleanSha).then(() => {
            copyBtn.textContent = 'Copied!';
            setTimeout(() => {
              copyBtn.textContent = 'Copy SHA-256';
            }, 2000);
          });
        });
      }
    })
    .catch(() => {
      // Keep static fallback safely when offline or before first release is published
    });
}

const yearEl = document.getElementById('copyright-year');
if (yearEl) yearEl.textContent = String(new Date().getFullYear());

hydrateSiteConfigAndRelease();
