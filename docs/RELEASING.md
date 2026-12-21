# Releasing PORTA outside the Play Store

PORTA is shared as a signed APK on GitHub Releases. A release is made by
pushing a version tag; nothing ships from an ordinary push.

## One time: create the release key

Do this yourself and keep the key. **If it is lost or replaced, every user has
to uninstall PORTA (and lose its data) before they can install an update.**

```bash
keytool -genkey -v -keystore porta-release.jks -keyalg RSA -keysize 2048 \
  -validity 10000 -alias porta
```

1. Back up `porta-release.jks` and its passwords in two safe places (for
   example a password manager and an offline drive). Never commit them.
2. In GitHub, Settings, Secrets and variables, Actions, add:
   - `ANDROID_KEYSTORE_BASE64`: the output of `base64 -w 0 porta-release.jks`
   - `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` (`porta`), `ANDROID_KEY_PASSWORD`
3. To build a release on your own computer, create `android/key.properties`
   (git-ignored) with `storeFile=app/release.jks` (copy the key to
   `android/app/release.jks`, also git-ignored), `storePassword`, `keyAlias`
   and `keyPassword`. Without it, a release build is signed with the debug key
   and must never be shared.

## Every release

1. Change `version:` in `pubspec.yaml` to the new name, for example `1.1.0+2`.
   Only the name (`1.1.0`) matters to the workflow; the build number comes
   from the CI run.
2. `flutter analyze` and the full `flutter test` pass.
3. **Update test:** install the previous release on a phone that has real
   data, then install the new release over it without uninstalling. Check that
   playlists, favorites, history and settings are still there.
4. Commit, then tag and push: `git tag v1.1.0 && git push origin v1.1.0`.
   The workflow checks the tag against `pubspec.yaml`, runs the checks,
   builds, confirms the APKs are not debug-signed, and creates the release.
5. Share the link `https://github.com/geofreypembwa/porta/releases/latest`.

## If a release is bad

Android cannot go back to an older build over a newer one. Delete the bad
release on GitHub so the `latest` link points at the previous one, fix the
problem, and ship a new, higher version. Keep old APKs.

## Changing saved data

New settings must default sensibly when an old file lacks them. If a change
cannot be read by older code, bump the file's version and write a converter.
