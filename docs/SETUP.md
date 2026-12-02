# Development setup

## Fedora and VS Code

Open the PORTA checkout in VS Code with the Dart and Flutter extensions. Flutter supplies the Dart SDK; Android Studio supports Android SDK and AVD management and provides the JDK.

- **Android:** Requires the Android SDK, accepted licenses, JDK 17+, and a physical device or emulator. The project pins Gradle 9.5.0 with Android Gradle Plugin 9.3.1 (`android/gradlew` is executable and wrapper verification hashes are tracked).
- **Linux desktop:** Requires Clang, CMake, Ninja, pkg-config, GTK development headers, and `libmpv` runtime/development libraries (`mpv-libs-devel` on Fedora) for `media_kit` media playback.
- **Windows / macOS / iOS:** Native runners (`com.brisk.porta`) are retained and require their respective host toolchains (Visual Studio C++ tools on Windows, Xcode on macOS).

See [Flutter platform setup](https://docs.flutter.dev/platform-integration) for OS package prerequisites.

## Common Commands

| Command | Purpose |
| --- | --- |
| `flutter doctor -v` | Verify Flutter, Android SDK, Java, and Linux toolchains. |
| `flutter pub get` | Resolve dependencies against `pubspec.lock`. |
| `flutter devices` | List connected physical devices, emulators, and desktop targets. |
| `flutter emulators --launch Pixel_7_Pro_API_35` | Boot the local Android emulator when no phone is attached. |
| `flutter run -d <device-id>` | Build and run interactively on Android or Linux (`-d linux`). |
| `flutter build apk --debug` | Build `build/app/outputs/flutter-apk/app-debug.apk` (`com.brisk.porta`). |

## Running PORTA

1. Select a connected Android phone, emulator, or `linux` desktop target.
2. Run `flutter run -d <target>` (or press **F5** in VS Code).
3. On first launch, tap **Get started** on the Welcome screen.
4. Use **Open a file** (or copy samples from [test/fixtures/](../test/fixtures/) into **Downloads** on Android) to test viewers and reopen items from **Recent**.

> **Emulator video diagnostic:** On some Android emulators, the default video surface can stay black while audio advances. Passing `--dart-define=PORTA_ANDROID_MEDIACODEC=true` enables the diagnostic MediaCodec fallback for testing.
