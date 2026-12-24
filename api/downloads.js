const GITHUB_REPO = process.env.GITHUB_RELEASES_REPO || 'msyncs-projects/quizroom';

function classifyAsset(filename) {
  const name = String(filename || '').split('/').pop() || '';
  const lower = name.toLowerCase();
  if (!name || lower.endsWith('.blockmap')) {
    return null;
  }
  if (lower.endsWith('.appimage')) {
    return { filename: name, platform: 'linux', label: 'Linux AppImage' };
  }
  if (lower.endsWith('.exe')) {
    return { filename: name, platform: 'windows', label: 'Windows Installer (.exe)' };
  }
  if (lower.endsWith('.dmg')) {
    return { filename: name, platform: 'macos', label: 'macOS Disk Image (.dmg)' };
  }
  if (lower.endsWith('.zip')) {
    if (lower.includes('win')) {
      return { filename: name, platform: 'windows', label: 'Windows Portable (.zip)' };
    }
    if (lower.includes('mac') || lower.includes('darwin')) {
      return { filename: name, platform: 'macos', label: 'macOS Archiv (.zip)' };
    }
    if (lower.includes('linux')) {
      return { filename: name, platform: 'linux', label: 'Linux Archiv (.zip)' };
    }
  }
  return null;
}

function extractSemver(filename) {
  const m = String(filename || '').match(/(\d+)\.(\d+)\.(\d+)/);
  if (!m) return null;
  return [Number(m[1]), Number(m[2]), Number(m[3])];
}

function compareReleaseEntry(a, b) {
  const va = extractSemver(a.filename);
  const vb = extractSemver(b.filename);
  if (va && vb) {
    for (let i = 0; i < 3; i += 1) {
      if (va[i] !== vb[i]) return va[i] - vb[i];
    }
  }
  const ta = a.uploadedAt ? Date.parse(a.uploadedAt) : 0;
  const tb = b.uploadedAt ? Date.parse(b.uploadedAt) : 0;
  if (ta !== tb) return ta - tb;
  return a.filename.localeCompare(b.filename);
}

function keepLatestPerVariant(items) {
  const latestByKey = new Map();
  for (const item of items) {
    const key = `${item.platform}::${item.label}`;
    const prev = latestByKey.get(key);
    if (!prev || compareReleaseEntry(item, prev) > 0) {
      latestByKey.set(key, item);
    }
  }
  return Array.from(latestByKey.values()).sort((a, b) => a.filename.localeCompare(b.filename));
}

export default async function handler(req, res) {
  if (req.method !== 'GET') {
    res.status(405).json({ error: 'Method not allowed' });
    return;
  }

  try {
    const headers = {
      accept: 'application/vnd.github+json',
      'user-agent': 'quizshow-portal',
    };
    if (process.env.GITHUB_TOKEN) {
      headers.authorization = `Bearer ${process.env.GITHUB_TOKEN}`;
    }

    const apiRes = await fetch(
      `https://api.github.com/repos/${GITHUB_REPO}/releases?per_page=10`,
      { headers },
    );
    if (!apiRes.ok) {
      res.status(200).json({ downloads: [], source: 'catalog-fallback' });
      return;
    }

    const releases = await apiRes.json();
    const allDownloads = [];
    if (Array.isArray(releases)) {
      for (const release of releases) {
        if (release.draft || release.prerelease || !Array.isArray(release.assets)) {
          continue;
        }
        for (const asset of release.assets) {
          const info = classifyAsset(asset.name);
          if (!info || !asset.browser_download_url) continue;
          allDownloads.push({
            filename: info.filename,
            platform: info.platform,
            label: info.label,
            sizeBytes: Number(asset.size) || 0,
            uploadedAt: asset.updated_at || release.published_at || null,
            url: asset.browser_download_url,
          });
        }
      }
    }

    const downloads = keepLatestPerVariant(allDownloads);
    res.setHeader('Cache-Control', 'public, s-maxage=300, stale-while-revalidate=600');
    res.status(200).json({ downloads, source: 'github-releases' });
  } catch (err) {
    res.status(200).json({
      downloads: [],
      source: 'catalog-fallback',
      error: err instanceof Error ? err.message : 'Internal error',
    });
  }
}
