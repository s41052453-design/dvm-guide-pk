# VET GUIDE — GitHub Actions Emulator Test

Free emulator smoke test for the VET GUIDE APK: install, launch, screenshots,
UI dump, logcat and crash check. Results download as the
`emulator-test-results` artifact on each run.

## One-time setup (repo admin)
1. Repo **Settings → Secrets and variables → Actions → Variables → New repository variable**
2. Name: `APK_URL`
3. Value: direct download URL of the APK (for Google Drive:
   `https://drive.usercontent.google.com/download?id=<FILE_ID>&export=download&confirm=t`)

The APK link stays in repo settings, not in the public code.

## Run a test
**Actions → VET GUIDE Emulator Test → Run workflow.**
Optionally paste a different `apk_url` and its `expected_md5`
(default MD5 is APK 34.16.07.0232 fix317 B). The run fails early if the
downloaded APK MD5 does not match, so an old APK cannot pass silently.

## Notes
- Emulator: Android 14 (API 34), Pixel 6 profile, Play Store x86_64 image
  (includes ARM translation for the app's ARM-only native libraries).
- This is a smoke test only. Google sign-in, real calls, camera, GPS and
  push still need a real phone / two-phone test.
