# Dune

Een simpele, snelle Mac-browser op WebKit. Vereist macOS 15.4 of nieuwer.

## Bouwen

    bash bouw.sh

Dit bouwt de app, zet hem in Programma's en opent hem. De eerste keer kan macOS vragen om de ontwikkelhulpmiddelen te installeren.

## Bijwerken

Kies in Dune **Dune > Werk Dune bij…**. Dune haalt dan de nieuwste code op, bouwt hem en opent opnieuw. De broncode staat daarvoor in `~/Library/Application Support/Dune/Bron`.

## Wat erin zit

| Onderdeel | Bestand |
| --- | --- |
| Venster, zoekbalk, opdrachten | `Sources/BrowserWindow.swift` |
| Verticale tabs en tegels | `Sources/Sidebar.swift` |
| Tabblad en navigatie | `Sources/Tab.swift` |
| Favicons | `Sources/Icons.swift` |
| Adblocker | `Sources/AdBlocker.swift`, `Sources/FilterList.swift`, `Sources/AdGaps.swift` |
| Extensies uit Chrome en Safari | `Sources/Extensions.swift`, `Sources/ExtensionList.swift` |
| Claude als zijpaneel | `Sources/ClaudePanel.swift` |
| Bediening door Claude (MCP) | `Sources/ClaudeControl.swift`, `Sources/ControlPolicy.swift`, `Sources/MCP.swift`, `Sources/LocalSocket.swift` |
| Toegang van Claude beheren | `Sources/ClaudeAccessPage.swift` |
| Apple Wachtwoorden | `Sources/Passwords.swift` |
| Webinspecteur | `Sources/Inspector.swift` |
| Suggesties in de zoekbalk | `Sources/Suggest.swift`, `Sources/SuggestionView.swift` |
| Downloads | `Sources/Downloads.swift` |
| Geschiedenis | `Sources/HistoryWindow.swift` |
| Agendaknop | `Sources/Agenda.swift` |
| Rechten per site | `Sources/SiteRights.swift` |
| Geluid en dempen | `Sources/PageAudio.swift` |
| Bijwerken | `Sources/Updater.swift`, `vervang.sh` |
| Beveiliging: nepsites, https, downloads | `Sources/Safety.swift`, `Sources/Quarantine.swift` |
| Bladwijzers | `Sources/Bookmarks.swift`, `Sources/BookmarkWindow.swift`, `Sources/BookmarkPage.swift` |
| Vandaag als startpagina | `Sources/Today.swift` |
| Menu's en start | `Sources/App.swift` |

Vandaag komt van de app Vandaag op dezelfde Mac (`127.0.0.1:47811`). Er staat geen token in deze code.

De adblocker haalt EasyList, EasyPrivacy en EasyDutch op bij de makers en ververst ze na vier dagen.

## Claude laten bedienen

1. Kies Dune > Claude > Beheer toegang (⇧⌘,).
2. Zet de schakelaar aan en klik op Koppel.
3. Sluit de Claude-app af met ⌘Q en open hem opnieuw.

In hetzelfde tabblad zie je per site wat Claude mag en wat hij het laatst deed.

De Claude-app start `Dune --mcp`. Dat hulpproces geeft opdrachten door via een besloten bestand (`claude.sock`), niet via een netwerkpoort.
Dune vraagt toestemming per site en een akkoord bij knoppen die het herkent als kopen, versturen of verwijderen. Die herkenning werkt op naam en is niet waterdicht.

## Test

    swiftc -parse-as-library Sources/Logic.swift Sources/FilterList.swift Sources/Safety.swift Sources/Bookmarks.swift Sources/Suggest.swift Tests/*.swift -o /tmp/dune-test && /tmp/dune-test

Op GitHub bouwt `.github/workflows/bouw.yml` de app op een echte Mac, bij elke push naar een andere tak dan main. In een privérepo kost dat Actions-minuten.
