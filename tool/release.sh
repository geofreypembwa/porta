#!/usr/bin/env bash
# Cuts a PORTA release: checks the changelog, sets the version, runs the
# checks, commits, tags and pushes. The pushed tag starts
# .github/workflows/release.yml.
set -euo pipefail

version="${1:-}"
if [ -z "$version" ]; then
  echo "usage: tool/release.sh <version>   (for example 0.0.3)"
  exit 64
fi
if ! [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Version must be MAJOR.MINOR.PATCH, for example 0.0.3."
  exit 64
fi

cd "$(dirname "$0")/.."

if [ -n "$(git status --porcelain)" ]; then
  echo "The working tree has changes. Commit or stash them first."
  exit 1
fi

if ! grep -q "^## \[$version\]" CHANGELOG.md; then
  echo "Add a '## [$version] — YYYY-MM-DD' section to CHANGELOG.md first."
  exit 1
fi

if git rev-parse -q --verify "refs/tags/v$version" >/dev/null; then
  echo "Tag v$version already exists."
  exit 1
fi

old_build="$(sed -n 's/^version: [0-9][0-9.]*+\([0-9][0-9]*\).*/\1/p' pubspec.yaml)"
if [ -z "$old_build" ]; then
  echo "pubspec.yaml needs a version like 0.0.2+2."
  exit 1
fi
build=$((old_build + 1))

# If a check fails, put the version files back so the tree stays clean.
restore() {
  status=$?
  if [ "$status" -ne 0 ]; then
    git checkout -- pubspec.yaml lib/app/app_info.dart
  fi
}
trap restore EXIT

sed -i -E "s/^version: .*/version: $version+$build/" pubspec.yaml
sed -i -E "s/^const portaVersion = '.*';/const portaVersion = '$version';/" lib/app/app_info.dart
sed -i -E "s/defaultValue: '[0-9]+',/defaultValue: '$build',/" lib/app/app_info.dart

echo "Set version $version+$build."
dart format --output=none --set-exit-if-changed lib test
flutter analyze
echo "Running the full test suite (about ten minutes)…"
NO_PROXY=127.0.0.1,localhost flutter test --no-pub

git add pubspec.yaml lib/app/app_info.dart
git commit -S -m "chore(release): PORTA $version"
git verify-commit HEAD
git tag -s "v$version" -m "PORTA $version"
git verify-tag "v$version"
git push origin main
git push origin "v$version"
echo "Pushed v$version. Watch the release run: gh run watch"
