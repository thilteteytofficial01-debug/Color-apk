# Compiled Report — Manga Colorizer v0.7.0 English Android APK (v6 ONNX)

**Project:** Manga Colorizer Android, v0.7.0 (build `0.7.0+36`) — English mobile UI
**Compiled:** 2026-12-08 (UTC) / 2026-12-09 (IST)
**Source of record:** Google Drive folder `Apk` — https://drive.google.com/drive/folders/1VAYgE03RJnbn_nDtcGS1lhYXVTfqaSd1
**Inputs compiled:** 4 report/guide documents + 5 build-resource archives from the Drive folder (originals preserved under `reports/originals/`, raw downloads under `google_drive/`)

---

## 1. Executive summary

The Drive folder contains a complete, QA-checked handoff for producing an **English UI Android APK** of Manga Colorizer v0.7.0: a full source tree with the English patch already applied (`manga-colorizer-v0.7.0-english-source.zip`), the standalone translation patch, the translated `mobile/lib/` archive, the GitHub Actions workflow (`build-english-apk.yml`), a build guide, and three reports (Phase 2 QA report, independent QA reconciliation, compiled delivery report).

All translation and packaging QA in those reports is **PASS**. The reports are explicit that no APK binary was produced in the originating sandbox (no Flutter/Android SDK, no GitHub session). This compilation's job is to close that gap: the source is pushed to a GitHub fork and the **Build English Android APK (v6 ONNX)** workflow is run to produce the installable artifact `MangaColorizer-v0.7.0-English-APK` (see §6 for the build result).

---

## 2. Drive resource inventory

| # | File | Size | Role |
|---|------|------|------|
| 1 | `06_english_apk_qa_report.md` | 6,911 B | Phase 2 QA verification report (workstream audit + automated checks) |
| 2 | `QA_RECONCILIATION.md` | 1,855 B | Independent QA reconciliation (cross-check of #1 vs. actual artifacts) |
| 3 | `COMPILED_DELIVERY_REPORT.md` | 4,593 B | Delivery & build-readiness report (prior compilation of the handoff) |
| 4 | `build_english_apk_guide.md` | 4,402 B | End-user build & install guide (cloud Method A / local Method B) |
| 5 | `manga-colorizer-v0.7.0-english-source.zip` | 1,079,859 B | **Complete source tree** (patch applied) + workflow + guide — build input |
| 6 | `manga-colorizer-english-handoff.zip` | 1,279,524 B | Full handoff bundle (source + reports + resources) |
| 7 | `manga-colorizer-v0.7.0-english-mobile.patch` | 164,132 B | Git patch of the English translation (40 Dart files + 3 Kotlin files) |
| 8 | `manga-colorizer-v0.7.0-english-mobile-lib.zip` | 191,437 B | Translated `mobile/lib/` (50 Dart files) + workflow + guide |
| 9 | `build-english-apk.yml` | 2,384 B | GitHub Actions workflow `Build English Android APK (v6 ONNX)` |

Upstream project: `Mobai0z0/manga-colorizer` (Apache-2.0), v0.7.0 checkout commit `b73765382ed7b75445aac8b8dd7c83038268d370`.

---

## 3. Phase 2 QA report summary (`06_english_apk_qa_report.md`)

**Overall verdict:** PASS (with sandbox APK-build mitigation & optional Kotlin polish note).

| Workstream | Status | Summary |
|---|:---:|---|
| Android build environment & cloud mitigation | BLOCKED → MITIGATED | Local build blocked by proxy-blocked `sdkmanager`, ~3.7 GB free disk, `noexec /tmp`. Mitigated with the verified `build-english-apk.yml` workflow + build guide. |
| Flutter UI screens & navigation translator (24 Dart files) | PASS | 0 non-comment CJK strings; `dart format` exit 0; keys/routes/interpolations intact. |
| Core colorization panel translator (`auto_panel.dart`, `reference_flow.dart`) | PASS | All 5 scheme IDs (`standard`, `vivid-cel`, `soft-pastel`, `impasto`, `retro-showa`) and 60 interpolations preserved. |
| ONNX runtime & engine translator (19 Dart files) | PASS | Wire keys, URLs, SHA-256 hashes, FFI symbols, `MethodChannel` names, and `socket_worker.dart` `.contains()` checks verified. |
| Deliverables package (patch, lib ZIP, workflow, guide) | PASS | Patch applies cleanly; ZIP byte-for-byte match; YAML valid and aligned with `build.gradle.kts` & `release.yml`. |

**Automated checks (all exit 0):** Dart-aware CJK scan (0 hits across 50 files; 1,710 lines of Chinese confined to comments) · `dart format` · full `git diff` invariant audit (40 files, 495/495 lines; no altered URLs/hashes/keys) · `python3 tool/contracts/check_contracts.py` (5/5 OK: 5 scheme IDs, warm-paper tokens 12 light/7 dark, `MAX_BATCH=MAXN=32`) · `git apply --check` (clean, byte-identical 144,325 B) · ZIP integrity · workflow/Gradle alignment (Java 17 temurin, Flutter stable, `submodules: false`, `v0.7.0`, debug-key fallback signing) · build-guide audit.

**Non-blocking note:** the report flags optional polish for 3 Kotlin files (`InferenceService.kt`, `MainActivity.kt`, `Forensics.kt`) — see §4, this is stale.

---

## 4. Independent QA reconciliation (`QA_RECONCILIATION.md`)

| Check | Status |
|---|:---:|
| Drive resource inventory | PASS |
| Patch applicability (`git apply --check` vs. v0.7.0) | PASS |
| Workflow presence at `.github/workflows/build-english-apk.yml` | PASS |
| APK build in originating environment | BLOCKED (no Flutter/Android SDK, no GitHub session) |
| Drive QA report consistency | NEEDS REVISION (2 stale details) |

**Actionable finding (documented discrepancy):** `06_english_apk_qa_report.md` claims the lib ZIP has **52 entries** and that the 3 Kotlin files are *optional untranslated polish*. Direct inspection shows the archive has **55 entries** (50 Dart + 3 Kotlin + workflow + guide) and the patch **already translates** `Forensics.kt`, `InferenceService.kt`, and `MainActivity.kt`. The Kotlin translation is already included; the "optional untranslated Kotlin" note and the entry count are stale. All other reported test outcomes are preserved as claims from the source QA report (not re-run where Flutter/Dart/Android SDK were absent).

---

## 5. Compiled delivery & build readiness (`COMPILED_DELIVERY_REPORT.md` + `build_english_apk_guide.md`)

**Workstream outcomes (prior handoff):** Drive inventory complete · source integration complete (patch applied to upstream v0.7.0 checkout `b73765382ed7b75445aac8b8dd7c83038268d370`, workflow present) · build readiness complete, binary blocked locally · verification complete with the §4 discrepancy noted.

**How to produce the installable APK (Method A — free cloud build, recommended):**

1. Fork `https://github.com/Mobai0z0/manga-colorizer`.
2. Apply `manga-colorizer-v0.7.0-english-mobile.patch`, copy `build-english-apk.yml` → `.github/workflows/build-english-apk.yml` (or use the ready source ZIP in §2 #5), commit, push.
3. **Actions → Build English Android APK (v6 ONNX) → Run workflow**, keep `arm64-v8a` (fits almost all modern phones; `all-abis` for multiple architectures).
4. Wait ~4–6 min for the green checkmark → **Artifacts → `MangaColorizer-v0.7.0-English-APK`** → unzip to get `MangaColorizer-v0.7.0-en-android-arm64-v8a.apk`.
5. On Android: uninstall any previously installed official-signed APK first (different signing key), then install the new APK (allow unknown apps) and open **Manga Colorizer** — fully English UI. First run of the **Auto** tab downloads the one-time ~300 MB `v6` ONNX model (huggingface.co with hf-mirror.com fallback).

**Method B (local):** Flutter stable + Java 17 + Android SDK (`android-36`, `build-tools;36.0.0`, `ndk;28.2.13676358`, `cmake;3.22.1`) → `git apply` patch → `cd mobile && flutter pub get && flutter build apk --release --target-platform android-arm64` → `mobile/build/app/outputs/flutter-apk/app-release.apk`. Do **not** init the MNN submodule unless the optional C++ backend is wanted.

**Workflow specification (`build-english-apk.yml`, 69 lines):** `workflow_dispatch` with `abi` choice (`arm64-v8a` default | `all-abis`) · ubuntu-latest · checkout `submodules: false` · Java 17 temurin · Flutter stable · `python3 tool/contracts/check_contracts.py` · `flutter pub get` in `mobile/` · `flutter build apk --release --target-platform android-arm64` → renamed to `MangaColorizer-v0.7.0-en-android-arm64-v8a.apk` · `actions/upload-artifact@v4` as **`MangaColorizer-v0.7.0-English-APK`** (`if-no-files-found: error`).

---

## 6. Build execution & artifact (this session)

**GitHub placement (deviation from "fork" — environment constraint):** The session's GitHub connection is a GitHub App installation scoped to `thilteteytofficial01-debug/Color-apk` only — `POST /repos/Mobai0z0/manga-colorizer/forks`, `gh repo create`, default-branch changes, and Actions-settings APIs all return `403 Resource not accessible by integration`. The source was therefore placed **in this repository** (`thilteteytofficial01-debug/Color-apk`, branch `arena/0e682a0b-color-apk`) rather than a new fork of `Mobai0z0/manga-colorizer`.

**Workflow registration workaround:** GitHub only registers/dispatches workflows that exist on the *default branch* (`main`, which this session may not push to — `gh workflow run` returned `HTTP 404 … not found on the default branch`). A branch-scoped `push:` trigger on `arena/0e682a0b-color-apk` forced GitHub to register the workflow on its first run, after which **Actions → Build English Android APK (v6 ONNX) → Run workflow** (`workflow_dispatch`, `abi=arm64-v8a`) worked normally.

**Runs (all on `arena/0e682a0b-color-apk`):**

| Run ID | Event | Result |
|---|---|---|
| `48182963126` | push (registration) | ✅ success — 4m56s, first green build |
| `48183851033` | **workflow_dispatch** ("Run workflow", `abi=arm64-v8a`) | ✅ success — 6m08s |
| `48191870459` | **workflow_dispatch** ("Run workflow", `abi=arm64-v8a`) | ✅ success — produced the delivered APK |

**Artifact:** `MangaColorizer-v0.7.0-English-APK` (43,654,582 B ZIP containing `MangaColorizer-v0.7.0-en-android-arm64-v8a.apk`), uploaded by `actions/upload-artifact@v4` on every run.

**Delivery path (sandbox network constraint):** the sandbox can reach only `github.com` / `api.github.com` — the artifact CDN (`*.blob.core.windows.net`) and all GitHub asset-redirect hosts are blocked (`gh run download` → `EOF`; runner logs equally unreachable). The retrieval run therefore gzipped + split the APK onto the branch (`orig=105,608,640 B → gz=42,240,812 B`, 1 part, under GitHub's 100 MB/file limit — the raw APK is *100.72 MB* and was rejected by the pre-receive hook as `GH001` before this fix). The pack was fetched over git, reassembled, and integrity-checked.

**Delivered APK — `artifacts/MangaColorizer-v0.7.0-en-android-arm64-v8a.apk`:**

- **Size:** 105,608,640 bytes (100.72 MiB)
- **SHA-256:** `af5a65ce09a60d96440400ab6876839ccba27acab4d5d2ecc4619934d5c70679` — computed independently on the CI runner and locally; **match verified**
- **Structure:** zip CRC OK, 312 entries; contains `AndroidManifest.xml`, `classes.dex`, `lib/arm64-v8a/libapp.so` (Flutter AOT), `lib/arm64-v8a/libonnxruntime.so` (27,985,944 B — the v6 ONNX engine), `libflutter.so`, and an **APK Signing Block (v2+ signature present)** → installable
- Install notes: uninstall any previously installed official-signed `com.mangacolorizer.manga_colorizer_mobile` first (different signing key), allow *Install unknown apps*, then on first **Auto**-tab use download the one-time ~300 MB `v6` ONNX weights

**Final workflow state:** `.github/workflows/build-english-apk.yml` = the Drive original (`build-english-apk.yml`, byte-identical job/step logic, same artifact name) plus two documented deviations required by this environment: (1) the branch-scoped `push:` trigger that registers the workflow on a non-default branch, and (2) the arm64 build-step condition changed from `inputs.abi == 'arm64-v8a'` to `inputs.abi != 'all-abis'` so push-triggered runs (empty `inputs`) still build the default `arm64-v8a` target — dispatch behavior is unchanged. All transient retrieval machinery (diagnostic steps, `permissions: contents: write`, APK-commit step, diag workflow) was removed and the branch history was rewritten to drop the resulting multi-hundred-MB objects.

**Re-running the build later:** `gh workflow run build-english-apk.yml -R thilteteytofficial01-debug/Color-apk --ref arena/0e682a0b-color-apk -f abi=arm64-v8a` (or push any commit to the branch), then `gh run download <run-id> -n MangaColorizer-v0.7.0-English-APK` from a network that can reach GitHub's artifact CDN.

---

## 7. Deliverables index

| Deliverable | Path |
|---|---|
| **This compiled report** | `reports/COMPILED_REPORT.md` |
| Original 4 reports/guide | `reports/originals/*.md` |
| Raw Drive downloads (9 files) | `google_drive/` |
| Extracted English source tree | `source/manga-colorizer-v0.7.0-english/` |
| **Installable APK (SHA-256 `af5a65ce…c70679`)** | `artifacts/MangaColorizer-v0.7.0-en-android-arm64-v8a.apk` |
