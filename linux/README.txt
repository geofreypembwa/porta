PORTA for Linux

Needs GTK 3 and libmpv:
  Fedora:          sudo dnf install gtk3 mpv-libs
  Ubuntu, Debian:  sudo apt install libgtk-3-0 libmpv2

Built for 64-bit PCs on Ubuntu 24.04. Systems older than that may not run it.

Haven also needs OpenSSL (installed on these already) and a keyring, which
GNOME and KDE provide.

Start it from this folder:
  ./porta
  ./porta some-file.pdf

To list PORTA among your applications and under "Open with", keep this folder
somewhere permanent, then from inside it:
  install -Dm644 data/com.brisk.porta.png ~/.local/share/icons/hicolor/256x256/apps/com.brisk.porta.png
  install -Dm644 data/com.brisk.porta.svg ~/.local/share/icons/hicolor/scalable/apps/com.brisk.porta.svg
  mkdir -p ~/.local/share/applications
  sed "s|^Exec=porta|Exec=\"$PWD/porta\"|" data/com.brisk.porta.desktop > ~/.local/share/applications/com.brisk.porta.desktop
  update-desktop-database ~/.local/share/applications

PORTA does not update itself on Linux. Newer versions:
https://github.com/geofreypembwa/porta/releases/latest
