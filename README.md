# Dune

Een simpele, snelle Mac-browser op WebKit. Vereist macOS 15.4 of nieuwer.

## Bouwen

    bash bouw.sh

Dit bouwt de app, zet hem in Programma's en opent hem. De eerste keer kan macOS vragen om de ontwikkelhulpmiddelen te installeren.

## Wat erin zit

| Onderdeel | Bestand |
| --- | --- |
| Venster, zoekbalk, opdrachten | `Sources/BrowserWindow.swift` |
| Verticale tabs en tegels | `Sources/Sidebar.swift` |
| Tabblad en navigatie | `Sources/Tab.swift` |
| Favicons | `Sources/Icons.swift` |
| Adblocker | `Sources/AdBlocker.swift`, `Sources/FilterList.swift` |
| Extensies uit Chrome en Safari | `Sources/Extensions.swift`, `Sources/ExtensionList.swift` |
| Claude als zijpaneel | `Sources/ClaudePanel.swift` |
| Vandaag als startpagina | `Sources/Today.swift` |
| Menu's en start | `Sources/App.swift` |

Vandaag komt van de app Vandaag op dezelfde Mac (`127.0.0.1:47811`). Er staat geen token in deze code.

De adblocker haalt EasyList, EasyPrivacy en EasyDutch op bij de makers en ververst ze na vier dagen.

## Test

    swiftc -parse-as-library Sources/Logic.swift Sources/FilterList.swift Tests/LogicTest.swift -o /tmp/dune-test && /tmp/dune-test

Op GitHub bouwt `.github/workflows/bouw.yml` de app bij elke push op een echte Mac. In een privérepo kost dat Actions-minuten.
