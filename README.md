# Quizshow — Download-Portal & Release-Workflow

Dieses Verzeichnis enthält ausschließlich die statische Website + Serverless-API (`api/downloads.js`) für den Download der Desktop-App und der `.quiz.zip`-Pakete (ohne den Anwendungs-Quellcode).

## Wie neue Dateien automatisch auf der Hauptseite erscheinen

Die Live-Website (`https://quizroom-azure.vercel.app`) liest alle veröffentlichten Desktop-Pakete **direkt über `/api/downloads` aus den GitHub Releases von `msyncs-projects/quizroom`**. Sobald ein neues Release erstellt wird, erscheinen die Downloads automatisch auf der Startseite — kostenlos, bis 2 GB pro Datei und ohne Blob-Limit.

### Lokal bauen & veröffentlichen

Lege einmalig im Ordner `code/` eine lokale Datei `.env.release` (wird von Git ignoriert) mit einem GitHub Personal Access Token (`contents: write`) an:

```env
GITHUB_TOKEN=github_pat_...
```

Danach reicht ein Befehl in `code/`:

```bash
pnpm run release:local
```

Das baut die App, erzeugt die Desktop-Pakete, exportiert alle Quizze aus `sample-quizzes/`, erstellt das passende GitHub Release und aktualisiert `catalog.json`.

## Lizenz

Veröffentlicht unter der [MIT-Lizenz](./LICENSE).
