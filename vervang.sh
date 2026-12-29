#!/bin/bash
# Vervangt Dune zodra de draaiende versie dicht is. Wordt gestart door Dune zelf.
# Gebruik: vervang.sh <proces> <nieuwe app> <plek van de app> <bestand voor een foutmelding>
proces=$1; nieuw=$2; plek=$3; melding=$4
[ -n "$proces" ] && [ -d "$nieuw" ] && [ "$(basename "$plek")" = "Dune.app" ] || exit 1
for _ in $(seq 1 300); do kill -0 "$proces" 2>/dev/null || break; sleep 0.2; done
# Blijft Dune open, bijvoorbeeld omdat een site nog iets vraagt, dan gebeurt er niets.
kill -0 "$proces" 2>/dev/null && exit 1
oud="$plek.oud"
rm -rf "$oud" 2>/dev/null
fout=""
if [ -e "$plek" ] && ! mv "$plek" "$oud" 2>/dev/null; then
  fout="macOS liet Dune zichzelf niet vervangen. Zet Dune aan bij Systeeminstellingen > Privacy en beveiliging > Appbeheer, en probeer het opnieuw."
elif ditto "$nieuw" "$plek"; then
  rm -rf "$oud"
else
  rm -rf "$plek"
  [ -e "$oud" ] && mv "$oud" "$plek"
  fout="De nieuwe versie kon niet worden neergezet. Je oude versie staat er weer."
fi
[ -n "$fout" ] && [ -n "$melding" ] && printf '%s' "$fout" > "$melding"
[ -n "${DUNE_TEST:-}" ] || open "$plek"
