# Color-apk — Manga Colorizer v0.8.0 English Android APK

This repository contains the **complete English-localized source tree** of [Manga Colorizer](https://github.com/Mobai0z0/manga-colorizer) **v0.7.0** (upstream checkout `b7376538`), extended in-tree with the CBZ batch colorize/export feature — current app version **0.8.0** (`0.8.0+37`) — plus the GitHub Actions workflow that compiles the installable English Android APK.

## Build the APK (cloud, no local toolchain needed)

1. Open the **Actions** tab → select **Build English Android APK (v6 ONNX)**.
2. Click **Run workflow**, keep `arm64-v8a` selected (fits almost all modern Android phones), press the green **Run workflow** button.
3. Wait ~4–6 minutes for the green checkmark.
4. Open the completed run → **Artifacts** → download **`MangaColorizer-v0.8.0-English-APK`**.
5. Unzip to get `MangaColorizer-v0.8.0-en-android-arm64-v8a.apk` and install it on your phone (allow *Install unknown apps*).

> If you previously installed the official Chinese APK (`com.mangacolorizer.manga_colorizer_mobile`), **uninstall it first** — the self-built APK uses a different signing key.
> On first launch of the **Auto** tab, the app downloads the one-time ~300 MB `v6` ONNX model weights (huggingface.co with hf-mirror.com fallback).

## What's inside

| Path | Purpose |
|---|---|
| `mobile/` | Flutter Android app — all UI/status/download/engine strings translated to English (50 Dart files; CJK remaining only in developer comments) |
| `.github/workflows/build-english-apk.yml` | Manual `workflow_dispatch` build workflow (Java 17, Flutter stable, contract checks, release APK, artifact upload) |
| `tool/contracts/check_contracts.py` | Cross-platform contract checks run as a CI gate |
| `BUILD_ENGLISH_APK_GUIDE.md` | Full build & install guide (cloud Method A / local Method B) |
| `reports/COMPILED_REPORT.md` | Compiled QA/delivery reports for this handoff (originals in `reports/originals/`) |

The English translation is provided as the patch `manga-colorizer-v0.7.0-english-mobile.patch` (already applied in this tree) sourced from the project's Drive handoff folder.

## CBZ batch colorize & export (added in this tree)

The **Auto** tab can import a whole comic archive and export the colorized pages:

- **Load CBZ** — picks a `.cbz` / `.zip`; pages are read with a random-access ZIP reader (the archive is never loaded into memory) and kept in **natural page order** (`page_2` before `page_10`).
- **Colorize CBZ** — runs every page through the same pipeline as single-image mode, with per-page progress and cancel; a broken page is skipped without aborting the batch.
- **Export & Share** — pick **PNG**, **WebP** (lossy, roughly half the size), or a self-contained **HTML reader** (single file with `Page i / N` captions in archive order), then share via the system share sheet. Batch results stay in a temp folder instead of the in-app gallery.

## Local build alternative

Requires Flutter stable, Java 17, Android SDK (`android-36`, `build-tools;36.0.0`, `ndk;28.2.13676358`, `cmake;3.22.1`):

```bash
cd mobile
flutter pub get
flutter build apk --release --target-platform android-arm64
# → mobile/build/app/outputs/flutter-apk/app-release.apk
```

Do **not** run `git submodule update --init` unless you want the optional MNN C++ backend — skipping it lets `CMakeLists.txt` build only the lightweight `forensics.c` for a much faster `v6` ONNX build.

## License

Apache-2.0 (inherited from upstream `Mobai0z0/manga-colorizer`; see `LICENSE` and `NOTICE`).
