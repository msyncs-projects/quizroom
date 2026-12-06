# Quizshow — Download-Portal & Release-Workflow

Dieses Verzeichnis enthält ausschließlich die statische Website + Serverless-API (`api/downloads.js`) für den Download der Desktop-App und der `.quiz.zip`-Pakete (ohne den Anwendungs-Quellcode).

## Wie neue Dateien automatisch auf der Hauptseite erscheinen

Die Live-Website (`https://quizroom-azure.vercel.app`) liest alle hochgeladenen Desktop-Pakete **direkt über `/api/downloads` aus dem Vercel Blob-Speicher (`releases/`)**. Sobald eine neue Datei hochgeladen wird, erscheint sie automatisch auf der Startseite.

### 1. Lokal bauen & direkt veröffentlichen (1 Befehl)

Lege einmalig im Ordner `code/` eine lokale Datei `.env.release` (wird von Git ignoriert) mit deinem `BLOB_READ_WRITE_TOKEN` an:

```env
BLOB_READ_WRITE_TOKEN=vercel_blob_rw_...
```

Danach reicht ein Befehl in `code/`:

```bash
pnpm run release:local
```

Das baut die App, erzeugt Linux `.AppImage` + Windows `.zip`, exportiert alle Quizze aus `sample-quizzes/` und lädt neue Pakete automatisch in Vercel Blob hoch.

### 2. Multi-OS-Workflow (Windows `.exe`, Linux `.AppImage`, macOS `.dmg`)

Eine vollständige GitHub-Actions-Vorlage liegt in `code/ci/release-desktop.yml`. Sie baut auf Windows, Linux und macOS parallel und lädt alle fertigen Installer direkt in denselben Vercel Blob-Speicher hoch.
