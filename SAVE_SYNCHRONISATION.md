# Dynamische FT2-Hauptfarmverwaltung

## Bedienung

In den Einstellungen „Spielstandordner auswählen …“ wählen und den übergeordneten Speicherordner freigeben,
der `farms.mlk` und den Unterordner `farms/` enthält. Der bisher ausgewählte
Bereichsordner allein reicht für Farmnamen und Identitäten nicht aus.

Die Hauptansicht zeigt bei einer registrierten Hauptfarm direkt deren Karte.
Ab zwei Farmen startet die Ansicht in der Übersicht mit vollständig anklickbaren
Karten. „Alle Farmen“ führt aus einer geöffneten Farm zurück. Die Übersicht
verwendet ein adaptives scrollbares LazyVGrid. Es gibt keine feste Kartenanzahl.
Karten können per Drag & Drop auf eine andere Karte gezogen werden. Die Zielkarte
wird umrandet; erst beim Ablegen wandert die gezogene Karte an deren Position.
Gespeichert wird die vorhandene Katalogreihenfolge, ohne zusätzlichen Sortierschlüssel.
Auch inaktive Karten können verschoben werden. Die volle FarmIdentity bestimmt
den Datensatz; neue Identitäten werden weiterhin angehängt. Andere Quellen
behalten ihre Arraypositionen, FT2-Dateien werden nicht verändert.
Die Einzelfarmkarte enthält Saisonbild, Saisonname, Countdown, kurzen Status und
die nächste Saison. Alle vier Saisonbilder stammen aus den vorhandenen Assets.

Über das Zahnrad oder das native Einstellungen-Menü öffnet sich SettingsView.
Nur dort stehen Spielstandordner-Auswahl, „Zugriff entfernen“ und der Zugriffsstatus.
Namen werden ausschließlich für die Anzeige getrimmt. Keine technischen Save-
Informationen werden dauerhaft auf den Farmkarten angezeigt.

Alle zehn Sekunden wird die aktive Speicherquelle im Hintergrund gelesen.
Neue Hauptfarmen und weitere Bereiche werden dabei automatisch berücksichtigt.
„Trennen“ beendet die Prüfung und erhält alle Referenzen. Die letzte Quelle
bleibt für die Anzeige bekannt; ihre Countdowns laufen weiter.

Manuelle Saisonwahl, Slider, Starten, Sekundenkorrekturen und „Jetzt gestartet“
sind vollständig entfernt, einschließlich ihrer Modellfelder und Methoden.
Eine vorhandene gültige automatische Referenz ist die einzige Saisonzeitbasis.
Ohne Referenz zeigt die Karte „Warte auf Spielstand“ statt einer erfundenen Saison.
Alte manuelle Werte im gespeicherten Katalog werden ignoriert und beim Speichern
nicht erneut geschrieben. Es bleibt kein manueller Fallback oder Offset aktiv.

## Identität und Persistenz

Die FT2-Identität ist `(sourceID, slotIndex, creation_time)`. Die Speicherquelle
besitzt eine persistierte UUID, einen Pfad und ein ausschließlich lesendes
Security-Scoped-Bookmark. Erneute Auswahl desselben normalisierten Pfads verwendet
wieder dieselbe Quellen-ID. Bookmark-Auffrischung verändert keine Farmidentität.
Eine Farmumbenennung ändert nur `name`, nicht Identität oder Referenz.
Doppelte Namen sind zulässig. Eine wiederverwendete Slot-ID mit anderer
Erstellungszeit erzeugt einen separaten Datensatz; der alte bleibt erhalten.
Zusätzlich sind interne Tracker-IDs stabile, nicht als FT2-Slot interpretierte IDs.

Der neue Katalog liegt in den eigenen UserDefaults unter `ft2FarmCatalog_v2`.
Die alte Vier-Farmen-Konfiguration unter `savedFarmsData_v1` wird nicht mehr
verwendet, gelesen oder neu geschrieben. Es gibt keine Legacy-Migration und
keine Archivmeldung. Bereits vorhandene `legacyFarms`-Felder in einem gültigen
v2-Katalog werden beim Dekodieren ignoriert und beim nächsten Speichern nicht
mehr ausgegeben. Aktive Farmen, Quellen, Auswahl und Referenzen bleiben erhalten. Ein noch vorhandener alter v1-UserDefaults-Schlüssel ist
wirkungslos; die App löscht ihn nicht eigenständig.

Die Auswahl verwendet weiterhin die komplette persistierte FarmIdentity.
Die Navigation selbst ist lokaler SwiftUI-Zustand und startet bei mehreren Farmen
in der Übersicht. preferredViewMode wird nicht mehr gelesen oder geschrieben;
vorhandene Werte werden beim erneuten Speichern entfernt, ohne Farmen, Quellen
oder Referenzen zu verändern. Ein vorhandener älterer selectedFarmID-Wert wird
beim Laden anhand des bestehenden Datensatzes in die FarmIdentity überführt.

Registrierung, momentane Verfügbarkeit und erfolgreich geprüfte Referenz werden
getrennt behandelt. Ein kompletter erfolgreicher Metadatenscan bestimmt die
Registrierung. Temporäre Lesefehler ändern sie nicht und blenden deshalb keine
zuletzt registrierte Farm als entfernt dar. Erst ein erfolgreicher Scan ohne diese
Identität markiert sie als inaktiv. Auf Karten: „Synchronisiert“ für eine erfolgreich geprüfte
Referenz, „Letzter Stand“ bei fortgerechneter Referenz ohne aktuelle Bestätigung,
„Warte auf Spielstand“ ohne Referenz. Inaktive Farmen zeigen immer
„Farm nicht mehr gefunden“, unabhängig von der erhaltenen Referenz. Diese Flags beeinflussen keine Zeitrechnung.

Ein erneuter erfolgreicher Scan aktualisiert den Namen auch ohne neuen Bereichs-
Save. Farmen, die in einem vollständigen gültigen Metadaten-Snapshot fehlen,
werden als nicht registriert markiert und bleiben gedimmt an ihrer bisherigen
Position sichtbar. Ihre letzte Referenz wird weitergerechnet. Nur die Aktion
„Farm endgültig löschen“ in der Detailansicht entfernt nach Bestätigung den
vollständigen Tracker-Datensatz. Sie löscht keine FT2-Dateien und prüft die volle
Identität und den inaktiven Zustand erneut vor dem Entfernen. Fehlende oder defekte
Metadaten verändern keine Referenzen. Ein anderer ausgewählter Quellordner erhält
eine eigene Identität; alte Datensätze bleiben erhalten. Ein umbenannter Ordner
funktioniert über sein Bookmark weiter; eine manuelle Auswahl unter einem neuen
Pfad kann eine neue Quellen-ID erzeugen. Diese Quellenzusammenführung ist offen.

## Lesen von farms.mlk

Beobachteter Metadatenstand, Version 347:

1. SaveStream.ConvertFromByte: `((byte XOR 255) + 31) modulo 256`.
2. Gzip entpacken mit CRC-/ISIZE-Prüfung, genau ein Stream, keine Restdaten.
3. UTF-8-JSON mit unquoted Eigenschaftsnamen normalisieren.
4. Typisiert `farms[].slotIndex`, `farms[].farm.creation_time` und
   `farms[].farm.name` lesen. Int64-Zeiten werden nicht über Double umgewandelt.

Die Normalisierung ist ein begrenzter struktureller Parser, keine Regex-Ersetzung
und keine Auswertung von Text. Er erhält escaped Strings, prüft doppelte Schlüssel,
Verschachtelung und Restdaten. JSONDecoder prüft anschließend die JSON-Syntax.
Doppelte Slot-IDs, ungültige Identitäten oder ältere unbekannte Metadatenversionen führen
zur Ablehnung des gesamten Snapshots. Bei einem Fehler wird keine Farm als gelöscht
interpretiert. Maximal 10.000 registrierte Farmen pro Metadatendokument.

## Bereichsauswahl und Zeitsemantik

Pro registrierter Hauptfarm werden nur exakt `farm_<ID>_<Index>.data` mit
kanonischem nichtnegativem Index ohne feste Obergrenze berücksichtigt, ohne Rekursion, Common-Dateien oder `.bak`.
Ein Bereich muss nicht bereits existieren. Der höchste gültige eingebettete
Zeitpunkt aus Feld 16 gewinnt. Alle vier Referenzwerte stammen gemeinsam aus
einer Bereichsdatei. Ein Save vor der Erstellungszeit der Farm wird ausgeschlossen,
damit bei Slot-Wiederverwendung keine alten Bereichsdateien übernommen werden.
Widersprüchliche neueste Saves mit gleichem Zeitpunkt werden abgelehnt.

Vor und nach dem Bereichsscan werden die Metadaten als stabile Snapshot-Datei
gelesen und verglichen. Eine Änderung verwirft das Gesamtergebnis. Dateien können
weiterhin zwischen den Scans entstehen oder verschwinden; der nächste Scan holt
auf. Das Verfahren stellt keine transaktionale FT2-Speicherung her.

Die bestehende Referenzarithmetik bleibt unverändert: UTC-.NET-DateTime-Ticks,
1020 Sekunden pro Saison, positiver Modulo 4080, absolute Systemzeit. Feld 15 ist
worldTicks, 18 nextSeasonChange, 21 currentSeason. Nur die sichtbare Restzeit nutzt
`min(remaining + 2, 1020)`. Die +2 Sekunden verändern weder Saison noch Wechsel.

## Beobachtete Zeitquellen und Anzeigekompensation

Ein isolierter Drei-Minuten-Vergleich vom 1. Oktober 2026 erfasste 1.800 Messungen
im Abstand von ungefähr 100 ms: `Date()` vor und nach dem Abruf von
`SteamUtils.GetServerRealTime()`, ergänzt um monotone Systemzeit. Verglichen wurde
der Mittelwert der beiden Systemzeitwerte mit der unveränderten Steam-Ganzsekunde.
Die Differenz Systemzeit minus Steam-Wert lag zwischen +0,602181 und +1,602624
Sekunden, im Mittel bei +1,115494 Sekunden. Die beobachteten Steam-Schritte waren
0 oder +1 Sekunde; es gab keine Rückwärtsschritte oder Mehrsekundensprünge. Die
Änderung der Systemzeit gegenüber der monotonen Zeit betrug insgesamt +0,001047
Sekunden und lieferte keinen Hinweis auf einen Systemzeitsprung von einer Sekunde.

Die ungefähr eine Sekunde breite Rohwert-Spanne ist mit Ganzsekundenquantisierung
und Abtastphase vereinbar; sie beweist keine entsprechende Schwankung eines
kontinuierlichen Offsets. Ohne Kenntnis der internen Quantisierung lässt sich
kein exakter kontinuierlicher Steam-/Systemzeitversatz bestimmen. Die Messung
allein erklärt weder einen festen Zwei-Sekunden-Versatz noch langfristige Drift.
FT2-Tickphase, Widget-Aktualisierung und die sichtbaren Countdown-Anzeigen wurden
in diesem Vergleich nicht mitgemessen. Ob das Spiel dabei geschlossen war,
wurde nicht überprüft.

Die +2 Sekunden sind deshalb eine empirische reine Anzeigekompensation, die
anschließend durch Vergleiche mit der sichtbaren Spielanzeige geprüft wurde.
Sie verändern weder die gespeicherte Referenz noch Saisonwechsel oder
Reminder-Termine. App, Tests und Build benötigen keine Steam-Bibliothek und
fragen keine Steam-Zeitquelle ab; die Synchronisationsbasis bleibt der
validierte Spielstand zusammen mit der realen Systemzeit.

## Schreibschutz und Grenzen

FT2SaveAccess ist die Produktionsschnittstelle zu FT2-Dateien: Darwin.open mit
O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, fstat, read, close. Keine Schreib-,
Rename-, Delete-, Reparatur- oder Attributoperationen. Reguläre Dateien, keine
Datei-Symlinks; auch ein verknüpfter Bereichsordner wird abgelehnt. Änderungen von
Größe, mtime oder ctime während des Lesens verwerfen den Snapshot. Keine temporären
Dateien in FT2-Verzeichnissen. Verarbeitung ausschließlich im Arbeitsspeicher.

Bookmark: securityScopeAllowOnlyReadAccess. Xcode: App-Sandbox aktiviert und
ENABLE_USER_SELECTED_FILES=readonly. Betriebssystembedingte Zugriffserfassung
wird von der App weder angefordert noch verändert.

Maximal 16 MiB komprimiert, 64 MiB entpackt, 64 Verschachtelungen und vier Millionen
Werte. Die Bereichsparsing-Regeln bleiben bestehen: eine bestätigte Version oder
eine strukturell validierte neuere Probeversion, keine doppelten
Objektfelder, gültige Zeiten, Saison 0...3, Restzeit >0 und <=1020, höchstens fünf
Minuten zukünftiger Speicherzeitpunkt. Neuere Saves ersetzen die Referenz; ältere,
gleichzeitige widersprüchliche oder kaputte Kandidaten nicht.

## Analyse: Löschen im aktuellen FT2-Code

Untersucht: Assembly-CSharp.dll, SHA256
`d7a7613849acb748d1d78801e5274f4993ff4670237e176f32bd9de4ade6a78e`.

- Core.SaveManager.DeleteSlot() ruft LocalFarmHeader.Delete() auf, entfernt den
  Slot aus `slots`, bereinigt gegebenenfalls currentFarm/selectedFarmIndex,
  sortiert die Liste, wählt eine Farm und ruft Save() auf.
- SaveManager.ToJson() serialisiert nur die aktuelle `slots`-Liste nach `farms`;
  SaveManager.Save() schreibt `farms.mlk`. Damit verschwindet der registrierte
  Eintrag beim erfolgreichen Speichern.
- LocalFarmHeader.Delete() ruft FarmData.DeleteFarm(header) auf. Diese Methode
  stellt über StorageManager.Post einen asynchronen PlayerIOOperation ein.
- Die IO-Überladung FarmData.DeleteFarm(storage, object) erzeugt ausschließlich
  GetFarmPath(false), prüft FileExists und ruft DeleteFile für die Common-Datei
  `farms/farm_<ID>.data` auf. Sie enthält keine Bereichsschleife und keine
  Löschaufrufe für Bereichsdateien oder `.bak`.

Registrierung und Dateilöschung sind daher keine atomare Operation. Aus dem
untersuchten Ablauf folgt insbesondere keine Garantie, dass alle Bereichsdateien
verschwinden. Der Tracker verwendet die Registrierung aus farms.mlk und bewahrt
verschwundene Identitäten auf; zurückgebliebene Dateinamen registrieren keine Farm.
Keine Löschfunktion des Spiels wurde ausgeführt.

ID-Vergabe: CreateSlot() ruft GetFreeSlot() auf; zufälliger Start 0...49, danach
inkrementieren, solange GetFarm(ID) einen registrierten Slot liefert. Keine
fortlaufenden IDs und keine feste Beschränkung auf vier Hauptfarmen.

## Prüfung

```sh
sh Tests/run-tests.sh
sh Tests/run-tests.sh '/pfad/zu/ft2-testspielstaenden' '<Benutzerordner>/Library/Application Support/Milkstone Studios/FarmTogether2/SteamStorage/<Steam-ID>'
```

Synthetische Testdateien werden nur in frischen temporären Testordnern erzeugt.
Die optionale Variante liest historische Bereichssaves und den echten Katalog,
vergleicht den Katalog mit der aktuellen Registrierung und prüft die Hashes
aller gelesenen Dateien vorher und nachher. Der zweite Testsatz prüft den Manager mit einer isolierten UserDefaults-
Suite, einschließlich Persistenz, Entfernung manueller Altzustände und unabhängiger Saisonreferenzen.

Der macOS-Build prüft die App-Integration. Auswahl, Wiederaufnahme des Bookmarks
und Sandbox-Zugriff müssen zusätzlich im normalen signierten Xcode-App-Lauf auf
dem Mac geprüft werden. Ein unsigned Build bestätigt diese Zugriffswege nicht.

## Versionsvertrauen

`FT2VersionPolicy.confirmed` in TrackerCore.swift ist die zentrale Freigabeliste,
aktuell `{347, 350, 352, 354, 357}`. Höhere Versionen werden defensiv mit denselben Struktur-, Typ-,
Datums- und Saisonprüfungen gelesen. Ältere unbekannte Versionen bleiben abgelehnt.
Neue Typbytes werden nicht geraten. Eine Versionsnummer wird nur gemeldet, wenn
sie tatsächlich aus dem Dokument gelesen werden konnte; ein beschädigter Gzip-
Stream kann daher ohne erkennbare Versionsnummer abgelehnt werden.

SaveReference speichert die Herkunftsversion. Alte persistierte Referenzen ohne
`saveVersion` stammen vom bisherigen strikt auf 347 beschränkten Parser und gelten
als 347. FarmCompatibility und Quellen-MetadataNotice werden im bestehenden
`ft2FarmCatalog_v2` mitgespeichert; ein Neustart macht unbestätigte Referenzen nicht
bestätigt. Referenz-/Countdownrechnung und `min(remaining + 2, 1020)` bleiben gleich.

Nur ein frischer, vollständiger Katalogscan einer bestätigten Version ist
registrierungsautoritativ. Ein unbestätigter Katalog darf keine Farm deaktivieren,
reaktivieren, umbenennen oder neu anlegen. Nur exakt passende, bereits registrierte
Identitäten können Plot-Referenzen übernehmen. Neue Identitäten, auch bei wieder-
verwendetem Slot, bleiben außerhalb der persistierten Farmverwaltung und erhalten
keinen Countdown. Ein zentraler Hinweis erklärt die zurückgestellten Änderungen.

Plot-Dateien werden weiterhin nach dem validierten eingebetteten Zeitpunkt gewählt.
Ein erkannter neuer inkompatibler Kandidat wird zusätzlich als Warnbefund erfasst,
auch wenn eine alte 347-Datei lesbar ist. Bei ungültigen Dateien ist ein Zeitstempel
kein sicherer Alters-/Eigentumsnachweis: die Versionswarnung bleibt deshalb
konservativ bestehen, solange dieser Kandidat vorliegt. Gleichzeitige Konflikte
und Konflikte mit der persistierten Referenz übernehmen keine neuen Zeitwerte.
Validierte Kandidaten vor creation_time bleiben ausgeschlossen.

Die UI unterscheidet grün Synchronisiert, orange Neue Spielstandversion erkannt,
und Letzter Stand – neue Spielstandversion bzw. Neue Spielstandversion nicht lesbar
bei fehlender Referenz. Detailtexte zeigen die tatsächlich bekannten Nummern.
Inaktive Farmen behalten Vorrang mit Farm nicht mehr gefunden.

Eine spätere Ergänzung der Freigabeliste ändert das Versionsvertrauen zentral.
Fehlerbefunde verschwinden nicht durch bloße Freigabe. Registrierungsänderungen
werden erst nach einem neuen vollständigen validierten Scan übernommen.
