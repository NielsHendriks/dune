# Duin (werktitel)

Een simpele, snelle Mac-browser op WebKit.

## Doel

- Zoekbalk bovenaan over de hele breedte
- Verticale tabs, met vastgezette tabs als tegels of als lijst
- Extensies uit Chrome en Safari via `WKWebExtension` (macOS 15.4 of nieuwer)
- Vandaag als ingebouwde startpagina

Het ontwerp staat in `ontwerp/`. De gegevens daarin zijn voorbeelden.

## Stand

- [x] Ontwerp
- [x] Adressen en zoekopdrachten herkennen (getest)
- [ ] Basis van de browser: geschreven, nog niet gebouwd op een Mac. Gebruikt nu nog gewone macOS-tabs.
- [ ] Zoekbalk en verticale tabs volgens het ontwerp
- [ ] Extensies
- [ ] Vandaag
- [ ] Bouwscript en app-icoon

## Test

    swiftc -parse-as-library Sources/Logic.swift Tests/LogicTest.swift -o /tmp/duin-test && /tmp/duin-test
