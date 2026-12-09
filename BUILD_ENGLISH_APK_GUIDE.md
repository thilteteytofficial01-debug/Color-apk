# How to Build & Install Your English `Manga Colorizer` Android APK (`v6` ONNX)

All **40 Dart files** containing Chinese UI, status, download, and engine strings under `mobile/lib/` (`495` lines) have been translated into natural English, verified for valid Dart syntax (`dart format`), verified to have **zero remaining non-comment Chinese strings**, and checked against `tool/contracts/check_contracts.py` (all 5 color schemes, warm-paper tokens, and batch limits intact).

> **Why an APK binary isn't pre-compiled inside this chat sandbox:** Building an Android release APK requires Android NDK (`28.2.13676358`), Android SDK (`android-36`), CMake `3.22.1`, and Gradle Maven caches (~4.5–5.5 GB of executable disk space plus Java HTTPS access to `dl.google.com`). This sandbox environment limits executable disk space (~3.7 GB free after Flutter) and blocks Java's `sdkmanager` behind its outbound proxy. Using the ready-made files below, GitHub's free cloud runner compiles the exact installable APK in ~4–6 minutes with **zero local PC setup**.

---

## Method A: Free Cloud Build via GitHub Actions (Recommended — No PC Tools Needed)

### Step 1: Fork the Repository
1. Sign in to GitHub and open `https://github.com/Mobai0z0/manga-colorizer`.
2. Click **Fork** (top-right) → **Create fork**.

### Step 2: Apply the English Translation & Workflow File
Choose either **Git CLI** (fastest) or **GitHub Web Upload**:

**Using Git on any PC/Termux:**
```bash
git clone https://github.com/<YOUR-GITHUB-USERNAME>/manga-colorizer.git
cd manga-colorizer
git apply /path/to/manga-colorizer-v0.7.0-english-mobile.patch
cp /path/to/build-english-apk.yml .github/workflows/build-english-apk.yml
git add mobile/lib .github/workflows/build-english-apk.yml
git commit -m "Translate Android mobile UI to English and add APK build workflow"
git push origin main
```

**Or using only a web browser (no Git needed):**
1. Unzip `manga-colorizer-v0.7.0-english-mobile-lib.zip` on your phone or PC.
2. In your GitHub fork, navigate to `mobile/lib/`, click **Add file → Upload files**, and drag in the translated files from `mobile/lib/` (keeping folder structure) → **Commit changes**.
3. Navigate to `.github/workflows/`, click **Add file → Upload files**, upload `build-english-apk.yml` → **Commit changes**.

### Step 3: Click "Run workflow" to Compile the APK
1. In your GitHub fork, open the **Actions** tab (if prompted, click **"I understand my workflows, go ahead and enable them"**).
2. In the left sidebar, click **Build English Android APK (v6 ONNX)**.
3. Click **Run workflow** → keep `arm64-v8a` selected (for almost all modern Android phones) → click the green **Run workflow** button.
4. Wait ~4–6 minutes for the green checkmark.
5. Click the completed run → scroll to **Artifacts** → download **`MangaColorizer-v0.8.0-English-APK.zip`**.
6. Unzip it to get **`MangaColorizer-v0.8.0-en-android-arm64-v8a.apk`**.

### Step 4: Install & Run on Android
1. If you already installed the Chinese APK (`com.mangacolorizer.manga_colorizer_mobile`), **uninstall it first** (because the official release APK and your self-built APK use different signing keys).
2. Copy/tap `MangaColorizer-v0.8.0-en-android-arm64-v8a.apk` on your phone and install it (allow **Install unknown apps** if prompted).
3. Open **Manga Colorizer** — every tab, button, setting, color scheme, and download prompt is now in English.
4. Open the **Auto** tab and download the one-time `v6` ONNX model weights (~300 MB / 286 MiB, with automatic `huggingface.co` → `hf-mirror.com` fallback).

---

## Method B: Build Locally on a PC (If You Already Have Flutter + Android Studio)

Requirements: **Flutter stable**, **Java 17 JDK**, **Android SDK (`android-36`, `build-tools;36.0.0`, `ndk;28.2.13676358`, `cmake;3.22.1`)**.

```bash
git clone https://github.com/Mobai0z0/manga-colorizer.git
cd manga-colorizer
git apply /path/to/manga-colorizer-v0.7.0-english-mobile.patch
cd mobile
flutter pub get
flutter build apk --release --target-platform android-arm64
```

Your installable English APK will be saved at:
`mobile/build/app/outputs/flutter-apk/app-release.apk`

*(Note: Do **not** run `git submodule update --init` unless you specifically want the optional MNN C++ backend. Skipping the submodule lets `CMakeLists.txt` build only the lightweight `forensics.c` library for a much faster `v6` ONNX build.)*
