function classifyBlob(pathname) {
  const filename = String(pathname || '').split('/').pop() || '';
  const lower = filename.toLowerCase();
  if (!filename || lower.endsWith('.blockmap')) {
    return null;
  }
  if (lower.endsWith('.appimage')) {
    return { filename, platform: 'linux', label: 'Linux AppImage' };
  }
  if (lower.endsWith('.exe')) {
    return { filename, platform: 'windows', label: 'Windows Installer (.exe)' };
  }
  if (lower.endsWith('.dmg')) {
    return { filename, platform: 'macos', label: 'macOS Disk Image (.dmg)' };
  }
  if (lower.endsWith('.zip')) {
    if (lower.includes('win')) {
      return { filename, platform: 'windows', label: 'Windows Portable (.zip)' };
    }
    if (lower.includes('mac') || lower.includes('darwin')) {
      return { filename, platform: 'macos', label: 'macOS Archiv (.zip)' };
    }
    if (lower.includes('linux')) {
      return { filename, platform: 'linux', label: 'Linux Archiv (.zip)' };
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

  const token = process.env.BLOB_READ_WRITE_TOKEN;
  if (!token) {
    res.status(200).json({ downloads: [], source: 'catalog-fallback' });
    return;
  }

  try {
    const apiRes = await fetch('https://blob.vercel-storage.com?prefix=releases/', {
      headers: {
        authorization: `Bearer ${token}`,
        'x-api-version': '7',
      },
    });
    if (!apiRes.ok) {
      res.status(502).json({ error: `Blob list failed (${apiRes.status})` });
      return;
    }

    const data = await apiRes.json();
    const blobs = Array.isArray(data.blobs) ? data.blobs : [];
    const allDownloads = blobs
      .map((blob) => {
        const info = classifyBlob(blob.pathname);
        if (!info) return null;
        return {
          filename: info.filename,
          platform: info.platform,
          label: info.label,
          sizeBytes: Number(blob.size) || 0,
          uploadedAt: blob.uploadedAt || null,
          url: blob.downloadUrl || blob.url,
        };
      })
      .filter(Boolean);
    const downloads = keepLatestPerVariant(allDownloads);

    res.setHeader('Cache-Control', 'public, s-maxage=60, stale-while-revalidate=300');
    res.status(200).json({ downloads, source: 'vercel-blob' });
  } catch (err) {
    res.status(500).json({ error: err instanceof Error ? err.message : 'Internal error' });
  }
}
