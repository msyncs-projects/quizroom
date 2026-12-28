function escapeHtml(str) {
  return String(str ?? '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
}

function detectOs() {
  const ua = (navigator.userAgent || '').toLowerCase();
  if (ua.includes('win')) return 'windows';
  if (ua.includes('mac')) return 'macos';
  if (ua.includes('linux')) return 'linux';
  return 'other';
}

function formatSize(bytes) {
  if (!Number.isFinite(bytes) || bytes <= 0) return '';
  if (bytes < 1024 * 1024) {
    return `${Math.max(1, Math.round(bytes / 1024))} KB`;
  }
  return `${(bytes / (1024 * 1024)).toFixed(1).replace('.', ',')} MB`;
}

function platformIcon(platform) {
  if (platform === 'windows') {
    return `<svg width="28" height="28" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M2 3.5L11 2.2V11.3H2V3.5ZM12.3 2L22 0.6V11.3H12.3V2ZM2 12.6H11V21.7L2 20.4V12.6ZM12.3 12.6H22V23.3L12.3 21.9V12.6Z"/></svg>`;
  }
  if (platform === 'linux') {
    return `<svg width="28" height="28" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true"><rect x="3" y="4" width="18" height="14"/><path d="M7 9L10 11.5L7 14"/><path d="M12 14H16"/><path d="M8 21H16"/></svg>`;
  }
  return `<svg width="28" height="28" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true"><rect x="3" y="4" width="18" height="13"/><path d="M2 20H22"/></svg>`;
}

const PLATFORMS = [
  {
    key: 'windows',
    title: 'Windows',
    subtitle: 'Windows 10 / 11 (64-Bit)',
    hint: 'ZIP entpacken und „quizshow.exe“ starten. Bei SmartScreen einmalig „Weitere Informationen → Trotzdem ausführen“ wählen.',
  },
  {
    key: 'linux',
    title: 'Linux',
    subtitle: 'AppImage (x86_64)',
    hint: 'Datei ausführbar machen (chmod +x Quizshow-*.AppImage) und direkt per Doppelklick starten.',
  },
  {
    key: 'macos',
    title: 'macOS',
    subtitle: 'Apple Silicon & Intel (.dmg)',
    hint: 'Öffnen der .dmg-Datei: Bei Gatekeeper beim ersten Start per Rechtsklick → Öffnen bestätigen.',
  },
];

async function init() {
  const visitorOs = detectOs();
  const catalogRes = await fetch('./catalog.json');
  const catalog = await catalogRes.json();

  let liveDownloads = [];
  try {
    const liveRes = await fetch('/api/downloads');
    if (liveRes.ok) {
      const liveData = await liveRes.json();
      if (Array.isArray(liveData.downloads) && liveData.downloads.length > 0) {
        liveDownloads = liveData.downloads;
      }
    }
  } catch {
    // Fall back to catalog.downloads
  }

  const versionTag = document.getElementById('release-version-tag');
  if (versionTag) {
    versionTag.textContent = catalog.version
      ? `Version v${catalog.version}`
      : '100% lokal & offline spielbar';
  }
  const topbarVersionTag = document.getElementById('topbar-version-tag');
  if (topbarVersionTag && catalog.version) {
    topbarVersionTag.textContent = `v${catalog.version}`;
  }

  const downloads =
    liveDownloads.length > 0
      ? liveDownloads
      : Array.isArray(catalog.downloads)
        ? catalog.downloads
        : [];
  const appGrid = document.getElementById('app-downloads-grid');
  appGrid.innerHTML = PLATFORMS.map((plat) => {
    const isRec = visitorOs === plat.key;
    const platAssets = downloads.filter((a) => a.platform === plat.key);

    const actionsHtml =
      platAssets.length > 0
        ? platAssets
            .map(
              (a) => `
          <a class="btn ${isRec ? 'btn-primary' : ''}" href="${escapeHtml(a.url)}" download="${escapeHtml(a.filename)}">
            <span>${escapeHtml(a.label)}</span>
            <span class="tabular">${formatSize(a.sizeBytes)}</span>
          </a>`,
            )
            .join('')
        : `<div class="notice">
            Aktuell noch kein Paket für ${plat.title} verfügbar.
          </div>`;

    return `
      <article class="card ${isRec ? 'is-recommended' : ''}">
        <div style="display:flex;flex-direction:column;gap:0.75rem;">
          <div class="card-top">
            <div class="card-title-row">
              <span style="color: var(--gold-bright);">${platformIcon(plat.key)}</span>
              <div>
                <h3>${plat.title}</h3>
                <div class="card-sub">${plat.subtitle}</div>
              </div>
            </div>
            ${isRec ? '<span class="tag tag-recommended">Dein System</span>' : ''}
          </div>
          <p class="card-hint">${plat.hint}</p>
        </div>
        <div style="display:flex;flex-direction:column;gap:0.5rem;">
          ${actionsHtml}
        </div>
      </article>`;
  }).join('');

  const quizCountTag = document.getElementById('quiz-count-tag');
  if (quizCountTag) {
    quizCountTag.textContent = `${catalog.quizzes.length} Quizze verfügbar`;
  }

  const quizGrid = document.getElementById('quiz-library-grid');
  quizGrid.innerHTML = catalog.quizzes
    .map(
      (q) => `
      <article class="card">
        <div style="display:flex;flex-direction:column;gap:0.6rem;">
          <h3>${escapeHtml(q.title)}</h3>
          <div style="display:flex;flex-wrap:wrap;gap:0.45rem;">
            <span class="tag tabular">${Number(q.categoryCount) || 0} Kategorien</span>
            <span class="tag tag-gold tabular">${Number(q.questionCount) || 0} Fragen</span>
            ${q.author ? `<span class="tag">von ${escapeHtml(q.author)}</span>` : ''}
          </div>
          <p class="card-hint">${escapeHtml(q.description || '')}</p>
        </div>
        <a class="btn btn-primary" href="${escapeHtml(q.file)}" download>
          <span>Quiz herunterladen (.quiz.zip)</span>
          <span>↓</span>
        </a>
      </article>`,
    )
    .join('');
}

init();

const copyBtn = document.getElementById('btn-copy-ai-prompt');
const promptEl = document.getElementById('ai-prompt-text');
if (copyBtn && promptEl) {
  copyBtn.addEventListener('click', async () => {
    const text = promptEl.textContent || '';
    try {
      await navigator.clipboard.writeText(text);
    } catch {
      const ta = document.createElement('textarea');
      ta.value = text;
      ta.style.position = 'fixed';
      ta.style.opacity = '0';
      document.body.appendChild(ta);
      ta.select();
      document.execCommand('copy');
      document.body.removeChild(ta);
    }
    const prev = copyBtn.textContent;
    copyBtn.textContent = '✓ Prompt kopiert!';
    window.setTimeout(() => {
      copyBtn.textContent = prev;
    }, 2000);
  });
}

const piCmdEl = document.getElementById('pi-install-cmd');
const copyPiBtn = document.getElementById('btn-copy-pi-cmd');
if (piCmdEl && window.location.protocol.startsWith('http')) {
  const baseUrl = window.location.origin;
  piCmdEl.textContent = `curl -fsSL ${baseUrl}/setup-pi.sh | sudo bash`;
}
if (copyPiBtn && piCmdEl) {
  copyPiBtn.addEventListener('click', async () => {
    const text = piCmdEl.textContent || '';
    try {
      await navigator.clipboard.writeText(text);
    } catch {
      const ta = document.createElement('textarea');
      ta.value = text;
      ta.style.position = 'fixed';
      ta.style.opacity = '0';
      document.body.appendChild(ta);
      ta.select();
      document.execCommand('copy');
      document.body.removeChild(ta);
    }
    const prev = copyPiBtn.textContent;
    copyPiBtn.textContent = '✓ Befehl kopiert!';
    window.setTimeout(() => {
      copyPiBtn.textContent = prev;
    }, 2000);
  });
}
