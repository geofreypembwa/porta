# PORTA release readiness

PORTA remains in release preparation following the [Phase 1 baseline](../milestones/phase-1-baseline.md). The reviewed APK (`com.brisk.porta`) is a debug build for local testing. Production identity signing, notices, and 16 KiB runtime checks require approval before public distribution.

## Release checklist

- [ ] **Physical video.** Confirm the default renderer on physical ARM64 hardware, or select a replacement after comparing both paths. The API 35 emulator default failure is confirmed. MediaCodec is a verified emulator diagnostic for the test fixture. No physical Android device was connected for acceptance.
- [ ] **Identity and signing.** Approve the permanent application ID and distribution channels. Release Gradle currently uses the debug signing configuration, and `apksigner` verified the debug certificate on the reviewed APK. For Play distribution, approve an upload key and Play App Signing plan. For direct distribution, approve the long-term app signing key and update strategy. Store credential references outside Git, require production credentials for the release task, and verify the final certificate on each distribution artifact. [Android app signing](https://developer.android.com/studio/publish/app-signing)
- [ ] **Packaged notices.** Produce an inventory by release artifact and ABI. Include exact binary origins, versions, hashes and upstream notices as well as Dart package licenses. Confirm corresponding-source and redistribution obligations for the actual native build configurations. Select the project license before distribution.
- [ ] **16 KiB compatibility.** The Milestone 13 debug APK passed ZIP alignment and all 12 included ELF entries’ load-segment alignment. It has a complete x86-64 emulator payload and partial ARM payloads. Verify the production AAB alignment request and resulting APK splits, then test the intended build on an ARM64 device reporting `adb shell getconf PAGE_SIZE` as `16384`. Use a true 16 KiB run without page-size compatibility mode masking issues. Exercise startup, PNG/BMP, PDF rasterization, audio, video and reopen. [Android 16 KiB guidance](https://developer.android.com/guide/practices/page-sizes)
- [ ] **Permissions and offline behavior.** The main manifest requests no broad storage or Internet access. The reviewed debug APK includes Internet for tooling. Inspect the merged production manifest. Repeat representative local file opens without an external route. Android picker, Recent grant cleanup and system Open with and Linux picker and Recent reopen have prior evidence.
- [ ] **Platform claims and reproducibility.** Keep Office labelled as a simplified preview and HTML as static content. Complete the Linux Back and manual accessibility checks before claiming complete desktop interaction coverage. Windows, macOS and iOS still need native builds and access checks. The verified Gradle Wrapper is present. Fresh-clone build reproducibility remains open.

## Physical Android video procedure

1. Use a physical ARM64 Android device on an intended supported OS. Record model, Android build, SoC/GPU, page size and the app artifact and renderer settings. If available, repeat on a second GPU family.
2. Use one profile build with the default renderer and a second otherwise matching build with `PORTA_ANDROID_MEDIACODEC=true`. Keep Impeller and the fixture constant. Select the same local H.264/AAC MP4 used for the controlled comparison. Use airplane mode and the Android system picker.
3. Capture two separated playback frames and check for visible motion and correct audio. Exercise pause/resume, seek, rotation, fullscreen, Home/return and Back. Record codec/container, whether real pixels changed, errors such as EGL or MediaCodec failures, and whether the view can reopen. Repeat for the codecs intended for release.
4. Treat a black picture or broken controls on the default path as a failed check. If only the alternate path passes, investigate and choose a shipping renderer before declaring the release gate closed.

## Notice evidence from the debug artifact

| Component | Evidence and follow-up |
| --- | --- |
| Inter and Plus Jakarta Sans | Both OFL texts are packaged as Flutter assets, and startup registers them with the license page. |
| Dart and Flutter packages | The compressed Flutter notices include identifiers for the Office, media and PDF wrapper packages. Record the resolved graph and licenses for the chosen release. Wrapper notices do not establish native dependency coverage. |
| Office fallback fonts | The APK contains 20 Office font assets. The engine's `THIRD_PARTY_LICENSES.md` identifies Liberation, Carlito and Caladea under OFL 1.1. The compressed Flutter notice bundle had no matching family names and the engine notice was not packaged as a separate asset. Include the applicable upstream font notices and check the final package. |
| Android playback | `media_kit_libs_android_video` 1.3.8 pins upstream Android libmpv build v1.1.7. Map exact artifacts and inspect mpv, FFmpeg and bundled codec dependency notices and build options. [Native build release](https://github.com/media-kit/libmpv-android-video-build/releases/tag/v1.1.7) |
| PDF and Linux native runtime | `pdfium_dart` 0.4.4 pins PDFium Chromium 8125. Include PDFium and bundled third-party notices beyond the Flutter wrapper. If Linux distribution ships libmpv or other native libraries, audit that distribution payload separately. [PDFium binaries upstream](https://github.com/bblanchon/pdfium-binaries) |

The [roadmap](../ROADMAP.md#future-modules-the-digital-workspace) tracks advanced modules after the viewer release checks.

## Follow-up Gates from Phase 1 Development

- **Physical Android checks:** Confirm wider video codecs/containers, hardware equalizer filters (`equalizer`, `bass`, `pan`, `stereotools`), Android PiP transitions, and lock-screen/Bluetooth media buttons on release devices. Physical MP4 picture/sound, background audio, Back navigation, and basic PNG/JPEG/PDF/TXT/HTML/DOCX/XLSX/PPTX opens were smoke-checked on Android 14 (`A202SH`).
- **Debug shared storage & device index:** `MANAGE_EXTERNAL_STORAGE` remains restricted to `android/app/src/debug/AndroidManifest.xml`; release keeps SAF picker and scoped grants. Verify removable SD/USB volumes and provider revocation on physical hardware before expanding storage features.
- **Documents & vendored Office engine:** `office_viewer_engine_dart` is vendored in `third_party/office_viewer_engine_dart` (MIT; bundled fonts under OFL 1.1). Include engine and font notices in release packaging, benchmark larger XLSX/DOCX/PPTX documents, and validate pinch-zoom and reference layout fidelity on physical Android hardware.
- **Audio remediation & scroll-collapse checks:** Confirm hardware equalizer availability on target phones and complete interactive swipe/Back regression checks for the `PremiumDock` and workspace scroll-collapse behavior.
