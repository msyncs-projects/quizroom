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

function classifyAsset(name) {
  const lower = name.toLowerCase();
  if (lower.endsWith('.blockmap')) return null;
  if (lower.endsWith('.appimage')) return { platform: 'linux', label: 'Linux AppImage' };
  if (lower.endsWith('.exe')) return { platform: 'windows', label: 'Windows Installer (.exe)' };
  if (lower.endsWith('.dmg')) return { platform: 'macos', label: 'macOS Disk Image (.dmg)' };
  if (lower.endsWith('.zip')) {
    if (lower.includes('win')) return { platform: 'windows', label: 'Windows Portable (.zip)' };
    if (lower.includes('mac') || lower.includes('darwin')) {
      return { platform: 'macos', label: 'macOS Archiv (.zip)' };
    }
    if (lower.includes('linux')) return { platform: 'linux', label: 'Linux Archiv (.zip)' };
  }
  return null;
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

  const releasesUrl = `https://github.com/${catalog.githubRepo}/releases`;
  const releasesLink = document.getElementById('releases-link');
  if (releasesLink) releasesLink.href = releasesUrl;

  let assets = [];
  let releaseTag = null;
  try {
    const relRes = await fetch(
      `https://api.github.com/repos/${catalog.githubRepo}/releases/latest`,
    );
    if (relRes.ok) {
      const rel = await relRes.json();
      releaseTag = rel.tag_name || null;
      assets = (rel.assets || [])
        .map((a) => {
          const info = classifyAsset(a.name);
          if (!info) return null;
          return {
            name: a.name,
            platform: info.platform,
            label: info.label,
            size: a.size,
            url: a.browser_download_url,
          };
        })
        .filter(Boolean);
    }
  } catch {
    // No release published yet or offline
  }

  const versionTag = document.getElementById('release-version-tag');
  if (versionTag) {
    versionTag.textContent = releaseTag ? `Version ${releaseTag}` : '100% lokal & offline spielbar';
  }

  const appGrid = document.getElementById('app-downloads-grid');
  appGrid.innerHTML = PLATFORMS.map((plat) => {
    const isRec = visitorOs === plat.key;
    const platAssets = assets.filter((a) => a.platform === plat.key);

    const actionsHtml =
      platAssets.length > 0
        ? platAssets
            .map(
              (a) => `
          <a class="btn ${isRec ? 'btn-primary' : ''}" href="${a.url}">
            <span>${a.label}</span>
            <span class="tabular">${formatSize(a.size)}</span>
          </a>`,
            )
            .join('')
        : `<div class="notice">
            Noch kein Release für ${plat.title} hochgeladen.
            <a href="${releasesUrl}" target="_blank" rel="noopener" style="color: var(--gold-bright);">GitHub Releases prüfen →</a>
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
          <h3>${q.title}</h3>
          <div style="display:flex;flex-wrap:wrap;gap:0.45rem;">
            <span class="tag tabular">${q.categoryCount} Kategorien</span>
            <span class="tag tag-gold tabular">${q.questionCount} Fragen</span>
            ${q.author ? `<span class="tag">von ${q.author}</span>` : ''}
          </div>
          <p class="card-hint">${q.description || ''}</p>
        </div>
        <a class="btn btn-primary" href="${q.file}" download>
          <span>Quiz herunterladen (.quiz.zip)</span>
          <span>↓</span>
        </a>
      </article>`,
    )
    .join('');
}

init();
