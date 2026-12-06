# Quizshow — Download-Portal & Quiz-Bibliothek

Dieses Verzeichnis enthält ausschließlich die statische Website für den Download der Desktop-App und der `.quiz.zip`-Pakete (ohne den Anwendungs-Quellcode).

## Installer für Windows / Linux / macOS veröffentlichen

1. Auf GitHub im Repository `msyncs-projects/quizroom` unter **Releases → Draft a new release** ein neues Release anlegen (z. B. Tag `v0.1.0`).
2. Die gebauten Dateien aus `code/apps/desktop/release/` hochladen:
   - `Quizshow-0.1.0.AppImage` (Linux)
   - `Quizshow-0.1.0-win.zip` (Windows)
   - optional `.exe` / `.dmg`
3. Die Website liest die Assets automatisch über die GitHub Releases API aus und zeigt die passenden Download-Buttons an.
