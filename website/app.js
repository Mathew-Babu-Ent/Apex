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

// 4. Option A: Request Access Modal + Backend Lead Submission + WhatsApp Fallback
function initOnboardingRequestModal() {
  const dialog = document.getElementById('request-modal');
  const form = document.getElementById('onboarding-request-form');
  const successPanel = document.getElementById('req-success-panel');
  const closeBtn = document.getElementById('request-modal-close');
  const doneBtn = document.getElementById('req-done-btn');
  const planSelect = document.getElementById('req-plan-id');
  const cycleSelect = document.getElementById('req-billing-cycle');
  const errorEl = document.getElementById('req-form-error');
  const submitBtn = document.getElementById('req-submit-btn');
  const waBtn = document.getElementById('req-whatsapp-btn');
  const waSuccessBtn = document.getElementById('req-success-wa-btn');
  const refCodeEl = document.getElementById('req-ref-code');

  if (!dialog || !form) return;

  const cfg = window.APEX_SITE_CONFIG || {};
  const waDigits = String(cfg.whatsappNumber || '').replace(/[^\d]/g, '');

  const buildWhatsAppHref = (referenceCode) => {
    const planLabel = planSelect?.options[planSelect.selectedIndex]?.text || 'Growth';
    const cycle = cycleSelect?.value || 'MONTHLY';
    const company = document.getElementById('req-company-name')?.value?.trim() || '';
    const cr = document.getElementById('req-cr-number')?.value?.trim() || '';
    const contact = document.getElementById('req-contact-name')?.value?.trim() || '';
    const email = document.getElementById('req-email')?.value?.trim() || '';

    const lines = [
      'Hello Apex Team, I would like to subscribe to Apex Financial OS.',
      `Plan: ${planLabel} (${cycle})`,
      referenceCode ? `Reference: ${referenceCode}` : '',
      company ? `Business: ${company}` : '',
      cr ? `CR: ${cr}` : '',
      contact ? `Name: ${contact}` : '',
      email ? `Email: ${email}` : '',
    ].filter(Boolean);

    const base = waDigits ? `https://wa.me/${waDigits}` : 'https://wa.me/';
    return `${base}?text=${encodeURIComponent(lines.join('\n'))}`;
  };

  const syncWhatsAppLink = () => {
    if (waBtn) waBtn.href = buildWhatsAppHref();
  };

  form.addEventListener('input', syncWhatsAppLink);
  form.addEventListener('change', syncWhatsAppLink);

  document.querySelectorAll('[data-request-plan]').forEach((trigger) => {
    trigger.addEventListener('click', (ev) => {
      ev.preventDefault();
      const chosenPlan = trigger.getAttribute('data-request-plan');
      if (chosenPlan && planSelect) {
        planSelect.value = chosenPlan;
      }
      if (errorEl) {
        errorEl.hidden = true;
        errorEl.textContent = '';
      }
      form.hidden = false;
      if (successPanel) successPanel.hidden = true;
      syncWhatsAppLink();
      if (typeof dialog.showModal === 'function') {
        dialog.showModal();
      }
    });
  });

  const closeDialog = () => {
    if (typeof dialog.close === 'function') {
      dialog.close();
    }
  };
  closeBtn?.addEventListener('click', closeDialog);
  doneBtn?.addEventListener('click', closeDialog);

  form.addEventListener('submit', async (ev) => {
    ev.preventDefault();
    if (errorEl) {
      errorEl.hidden = true;
      errorEl.textContent = '';
    }

    if (!form.reportValidity()) return;

    const apiBase = toSafeHttpUrl(cfg.apiBaseUrl);
    if (!apiBase) {
      if (errorEl) {
        errorEl.textContent =
          'Online request form is not connected yet. Please click "Send via WhatsApp" to send your order directly.';
        errorEl.hidden = false;
      }
      return;
    }

    const payload = {
      planId: planSelect?.value || 'plan_growth',
      billingCycle: cycleSelect?.value || 'MONTHLY',
      companyName: document.getElementById('req-company-name')?.value?.trim() || '',
      crNumber: document.getElementById('req-cr-number')?.value?.trim() || undefined,
      contactName: document.getElementById('req-contact-name')?.value?.trim() || '',
      phone: document.getElementById('req-phone')?.value?.trim() || '',
      email: document.getElementById('req-email')?.value?.trim() || '',
      notes: document.getElementById('req-notes')?.value?.trim() || undefined,
    };

    if (submitBtn) {
      submitBtn.disabled = true;
      submitBtn.textContent = 'Submitting...';
    }

    try {
      const res = await fetch(`${apiBase.replace(/\/+$/, '')}/api/v1/public/onboarding-requests`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', Accept: 'application/json' },
        body: JSON.stringify(payload),
      });
      const data = await res.json().catch(() => ({}));
      if (!res.ok) {
        throw new Error(data.message || `Request failed (${res.status})`);
      }

      const refCode = data?.request?.referenceCode || 'REQ-SUBMITTED';
      if (refCodeEl) refCodeEl.textContent = refCode;
      if (waSuccessBtn) waSuccessBtn.href = buildWhatsAppHref(refCode);
      form.hidden = true;
      if (successPanel) successPanel.hidden = false;
    } catch (err) {
      if (errorEl) {
        errorEl.textContent = err?.message || 'Unable to submit right now. Please use "Send via WhatsApp".';
        errorEl.hidden = false;
      }
    } finally {
      if (submitBtn) {
        submitBtn.disabled = false;
        submitBtn.textContent = 'Submit Request';
      }
    }
  });
}

initOnboardingRequestModal();
