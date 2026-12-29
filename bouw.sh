#!/bin/bash
# Bouwt Dune.app. Gebruik: bash bouw.sh            (bouwt, zet hem in Programma's en opent hem)
#                         bash bouw.sh --alleen-bouwen
set -euo pipefail
cd "$(dirname "$0")"

if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "De ontwikkelhulpmiddelen van Apple ontbreken nog. Er opent nu een venster om ze te installeren."
  echo "Start dit script daarna opnieuw."
  xcode-select --install || true
  exit 1
fi

versie=$(sw_vers -productVersion)
if [ "$(printf '%s\n15.4\n' "$versie" | sort -V | head -1)" != "15.4" ]; then
  echo "Dune heeft macOS 15.4 of nieuwer nodig. Deze Mac heeft $versie."
  exit 1
fi

mkdir -p build
app=build/Dune.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

echo "Dune bouwen…"
if ! xcrun swiftc -O -swift-version 5 -parse-as-library -module-name Dune \
  -target "$(uname -m)-apple-macos15.4" -sdk "$(xcrun --show-sdk-path)" \
  Sources/*.swift -o "$app/Contents/MacOS/Dune" 2> build/bouwlog.txt; then
  grep -E "error:" build/bouwlog.txt || cat build/bouwlog.txt
  echo
  echo "Bouwen is mislukt. De volledige melding staat in $(pwd)/build/bouwlog.txt"
  exit 1
fi

cp Info.plist "$app/Contents/Info.plist"
# Zo weet Dune bij het bijwerken welke versie er draait.
if commit=$(git rev-parse HEAD 2>/dev/null); then
  /usr/libexec/PlistBuddy -c "Add :DuneCommit string $commit" "$app/Contents/Info.plist"
fi
cp Dune.icns "$app/Contents/Resources/Dune.icns"
# De afgeschermde runtime voorkomt dat andere programma's code in Dune laden of meekijken.
codesign --force --options runtime --entitlements Dune.entitlements --sign - "$app"
codesign --verify --strict "$app"
echo "Klaar: $(pwd)/$app"

if [ "${1:-}" != "--alleen-bouwen" ]; then
  # Dune bewaart de broncode op een vaste plek, zodat de knop "Werk Dune bij" werkt en je deze map mag weggooien.
  bron="$HOME/Library/Application Support/Dune/Bron"
  if [ -d .git ] && [ "$(pwd -P)" != "$bron" ]; then
    mkdir -p "$(dirname "$bron")"
    chmod 700 "$(dirname "$bron")"
    rm -rf "$bron"
    ditto . "$bron"
    rm -rf "$bron/build"
  fi
  osascript -e 'tell application id "nl.nielshendriks.dune" to quit' >/dev/null 2>&1 || true
  sleep 1
  doel="/Applications"
  [ -w "$doel" ] || { doel="$HOME/Applications"; mkdir -p "$doel"; }
  if [ -e "$doel/Dune.app" ] && ! grep -q "nl.nielshendriks.dune" "$doel/Dune.app/Contents/Info.plist" 2>/dev/null; then
    echo "In $doel staat al een andere app die Dune heet. Die laat ik staan; jouw versie staat in $(pwd)/build."
    exit 1
  fi
  rm -rf "$doel/Dune.app"
  ditto "$app" "$doel/Dune.app"
  open "$doel/Dune.app"
  echo "Dune staat in $doel en is geopend."
fi
