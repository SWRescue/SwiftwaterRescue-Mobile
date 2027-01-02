# Swiftwater Rescue – native App

Native App für Android und iOS der Plattform **Swiftwater Rescue** für die Wasserrettung, gebaut mit Flutter.
Der Server (ASP.NET Core) und die Web-App (Angular) liegen in einem eigenen, nicht öffentlichen Repository; die App
spricht mit ihnen nur über die dokumentierte API. Lizenz: [MIT](LICENSE).

## Server-Anbindung

- **Zwei Arten von Servern:** Konten auf einem Server der bisherigen PHP-Version laufen über deren JSON-API
  (`?r=<route>`, Token im Header `X-Token`), Konten auf einem neuen Server über die **Brücke**.
- **Neue API:** `lib/neu/` ist die Datenschicht für die neue API (`/api/konto/…`, `/api/t/{mandant}/…`,
  `Authorization: Bearer`, Fehler als ProblemDetails mit `code`): `api.dart` (HTTP, Erneuern), `sitzung.dart` (Anmeldung
  mit Zwei-Faktor, Wahl der Organisation, Token-Form `NeuToken`), `ids.dart` (GUID v7 ↔ Zahl) und `bruecke.dart`.
- **Brücke:** `Api.call` gibt Routen von Konten auf einem neuen Server an `Bruecke.fuer(base, token)` weiter. Die Tabelle
  `_routen` übersetzt jede alte Route auf die neuen Endpunkte und rechnet die Antwort in die alte Form um (Kennungen als
  Zahlen, Zeiten in Sekunden, alte Feldnamen). Unbekannte Routen melden «noch nicht verfügbar».
- **API-Vertrag:** `api/swiftwater.json` ist der Teil der OpenAPI-Beschreibung des Servers, den die App nutzt. Die Datei
  und die Demo-Szenarien in `assets/demo/` kommen automatisch per PR «Abgleich mit dem Server»; **nicht von Hand ändern.**
  Braucht die App einen neuen Endpunkt, entsteht er zuerst auf dem Server und kommt mit dem nächsten Abgleich hierher.
- **Übergangs-App:** Meldet ein alter Server in der Route `version` das Feld `umzug`, zeigt die Kontenliste einen Hinweis.
  «Umstellen» meldet dasselbe Konto am neuen Server an (Organisation vorgewählt), «Im Browser öffnen» die neue Web-App
  (`lib/umzug.dart`).
- **Einladung der Organisation:** Die Web-App zeigt unter «Mit der App verbinden» einen QR-Code mit dem Link
  `<server>/app/<kennung>` (ohne Zugangsdaten). Die Anmeldung scannt ihn (`mobile_scanner`) oder nimmt den eingefügten
  Link im Feld «Server-Adresse» an, zeigt den Namen der Organisation (`GET /api/t/{mandant}/info`) und wählt sie nach
  der Anmeldung ohne Rückfrage (`lib/einladung.dart`). Abgemeldete Konten sind in der Kontenliste rot umrandet, mit
  «Neu anmelden» und «Entfernen» direkt auf der Karte.
- **Wörterbücher:** `assets/i18n/` steht für sich (Schlüssel = deutscher Text). Der Punkt der letzten Sichtung heisst im Text `{LS}`: in Deutsch das Kürzel der Organisation (`lsKuerzel` aus `GET /api/t/{mandant}/einstellungen`, je Konto gemerkt, Standard «LS»), sonst LKP, DPC oder UPN.

## Was die App kann

- **Mehrere Backends:** Mit «Backend hinzufügen» meldet man sich mit Server-Adresse (wie die der Web-App, z. B. `https://example.ch/`), Benutzername und Passwort an. Jedes Backend ist einzeln **aktiv** schaltbar. Auf allen aktiven Backends kommen gleichzeitig Alarme, Nachrichten an einen selbst und das Einsatzende an.
- **Einsatz-App nativ (ohne WebView):** Ein Antippen öffnet die Einsatz-App des Backends, schon angemeldet, ganz in Flutter (`lib/inc/`). Karte (flutter_map mit denselben Anbietern wie die Web-App, drehbar), Kartenknöpfe und Seitenfenster (Einsatzkräfte, Nachrichten, Rettlinge, Markierungen & Bereiche, Flussdistanz), Suchgebiet entlang des Gewässers, Fenster «Ansicht», Kamerafokus und Auto-Übersicht, ☰-Menü mit den Registern Einsatz/Leitung/Übung/Log/Info, Einsatz starten und vorbereitete Übungen, Profil. Die Abläufe, Routen und Texte entsprechen der Web-App. Die Verwaltung, «Meine Einsätze» und das Rechtliche öffnen sich in der App in einer WebView (`lib/inc/web.dart`), angemeldet mit dem Konto (die App setzt `sw_token` vor dem ersten Skript); «Zur Einsatz-App» führt zur Karte zurück, Dateien (AAR, CSV) gibt die Web-App über `saveBlob` an die App, die sie zum Teilen bzw. Speichern anbietet. Noch nicht nativ: Gross-Modus des Logs, freie Fragen an den AI-Assistenten und dessen Modus «Begleitend».
- **Demo-Modus (Issue #74):** In der Kontenliste, auch ohne Konto: «Mit Beispieldaten» (ein fiktiver Einsatz, der beim Alarmeingang beginnt; Auswahl «Szenario» wie im Web, Luzern, Bern, Zürich u. a., Dateien in `assets/demo/`, eine Kopie aus dem Server-Repo) oder «Ohne Daten». Die native Einsatz-App läuft dann mit einem simulierten Backend in der App (`lib/demo.dart`, gleich wie der Demo-Modus der Web-App): kein Server, keine Überwachung, kein Push, kein Teilen im Hintergrund; simulierte Einsatzkräfte nehmen an, fahren hin, senden Nachrichten und finden den Rettling. Die Kennzeichnung «DEMO» unter dem Menüknopf schaltet Simulation und Leitungsrechte um, startet neu oder beendet das Demo. Der Stand bleibt bis zum Neustart der App. «Ohne Daten» übernimmt die festen Standorte, Einsatztypen, Spezialrollen, Einrückoptionen und Einstellungen des angemeldeten Kontos (bei mehreren Auswahl), nur gelesen.
- **Eigene Anmeldung je Gerät:** Die App erhält eine Gerätesitzung. Sie meldet weder den Browser noch andere Geräte ab. Im Profil der Web-App stehen die angemeldeten Apps unter «Angemeldete Apps».
- **Alarme wie in der Web-App:**

  | Alarmstufe | Verhalten |
  |---|---|
  | kritisch | Vollbild und Weckton (Android: als Wecker mit mind. 80 % Lautstärke, auch lautlos und bei «Nicht stören», bis man die Meldung antippt oder quittiert, höchstens 5 min) |
  | hoch | Vollbild und einmaliger Ton |
  | normal | gewöhnliche Meldung |
  | leise | Meldung ohne Ton |
  | keine | nichts |

  Die Meldungen nutzen dieselben Schlüssel wie die Web-App (`i:`, `m:`, `e:`), deshalb meldet nichts doppelt. Unter iOS zeigt das System Push-Nachrichten selbst an, eine Meldung der App ersetzt sie dort nicht: Ist das Konto für Push angemeldet, meldet die App Alarm, Nachrichten und Einsatzende im Hintergrund deshalb nicht noch selbst (Issue #184). Ist die Einsatz-App eines Kontos offen, zeigt sie Alarme als Vollbild in der Karte (kritisch mit Weckton über dieselbe Meldung, die «Nicht stören» umgeht); «Quittieren» schliesst die Meldung. Die Überwachung bleibt dann für dieses Konto still. Antippen einer Meldung öffnet die Einsatz-App des Kontos auf dem Einsatzgebiet (Suchgebiet und LS, ohne Einsatzkräfte), ebenso das Annehmen mit einer Einrückoption.

  Ob ein Alarm kritisch ist, bestimmt der Einsatztyp auf dem Server (Verwaltung → Einsatz → «Einsatztypen», Alarmstufe). Angelegt sind «Einsatz» kritisch und «Übung» normal; eine Übung ist nur im persönlichen Übungsmodus kritisch.

  **Ton kritischer Alarme** (Issue #171): im Profil, Karte «Alarmierung», je Backend und Einsatztyp wählbar (Signalhörner, Sirenen, Melodien, Ton des Systems) mit «▶ Probe»; ohne eigene Wahl gilt die Vorgabe des Einsatztyps (Verwaltung → «Einsatztypen»). Die Töne liegen in `assets/sounds/` (neue Töne zusätzlich in `lib/sounds.dart` eintragen, `_ver` dort erhöhen und den Ton auch auf dem Server bekannt machen). Android spielt die Datei als Wecker in Schleife, iOS einmal (höchstens 30 s) aus `Library/Sounds`, auch bei Push (der Server nennt den Ton über `push_native.snd`).
- **Standort:** Ist die Einsatz-App offen, teilt sie den Standort selbst (`inc/store.dart`, mit «auf dem Gewässer» aus dem geladenen Gewässernetz). Sonst teilt ihn im Einsatz der Hintergrund (`track.dart`), bis man austritt oder der Einsatz endet. Die Ortung ist adaptiv (`ortung.dart`): in Bewegung (ab 1 m/s, mehr als 25 m vom Ruhepunkt, Bewegungssensor), nahe am Gewässer (unter 50 m) oder mit Totmann bzw. Wasserzeit alle 5 s, sonst alle 20 s und unter Android mit Distanzfilter 10 m; nach einer Bewegung bleibt sie 2 min häufig. Bei höchstens 20 % Akku ohne Ladekabel meldet sie seltener (10 s bzw. 60 s, Distanzfilter 25 m). Unter iOS bleibt der gemeinsame Positionsstrom unverändert, nur die Meldungen werden seltener. Jede Meldung vom Gerät enthält den Akkustand (`akku.dart`, Felder `akku` und `laedt`), den die Einsatzleitung in Personenliste und Lagekarte sieht. Bei gesperrtem Bildschirm braucht es dafür «Immer zulassen» (Android: der Dienst läuft dann zusätzlich als Standort-Dienst, sonst erhält er ab Android 14 keine Positionen); die App fragt einmal danach und zeigt den Stand in ihren Einstellungen. Im Hintergrund kennt die App kein Gewässernetz: Positionen gelten dort nie als «auf dem Gewässer». Unter iOS gibt es in geolocator nur einen Positionsstrom; wer ihn zuerst öffnet, bestimmt die Einstellungen. Einsatz-App und Hintergrund nutzen deshalb dieselben (`locSettings`, mit `allowBackgroundLocationUpdates`), sonst stoppte iOS die Ortung beim Sperren (Issue #183). Den Stand je Konto (zuletzt gesendet, Fehler) zeigt die Kontenliste (`LocStat`, `trk_<id>`); Fehler der Ortung, Ablehnungen des Servers und Störungen ab 1 min meldet die App ins Applikationslog (ohne Koordinaten).
- **Kartenknöpfe anpassen** (nur neuer Server und Demo): Fest auf der Karte stehen Kamerafokus, Einsatzkräfte, Rettlinge, Nachrichten, Aufträge, Einsatzstellen, Rückzug und Posten. Alle weiteren Funktionen gibt der Einsatztyp vor oder wählt man selbst: mit dem Stift-Knopf unter den Kartenknöpfen oder im ☰-Menü («Lage», «Werkzeuge», «Leitung»), dort auch sortieren. Die Wahl liegt im Konto, getrennt für Handys und für Tablets/Computer (kürzere Seite ab 600). Funktionen ohne eigenes Fenster öffnen das Menü bei ihrer Zeile. Ohne Netz gilt die letzte Wahl. Anheftbar nur in der Web-App: «Markierung setzen», KI-Assistent, Suchqualität; ihre Wahl bleibt erhalten.
- **Funkplan** (nur neuer Server, nicht im Demo): zeigt, was am Funkgerät einzustellen ist und wer wie gerufen wird; er ersetzt das Funkgerät nicht. Kanal, Ausweichkanal, Zone, Sprechgruppe und Hinweis stehen im Fenster «Funk» bei Live-Konferenz und Durchsagen, Kanal und Zone auch unter der Sprechtaste auf der Karte, gelb, wenn sie für diesen Einsatz gewechselt sind. «Funkplan» nennt den eigenen Rufnamen, alle Rufnamen und den Stand, ohne Netz den letzten bekannten. Die Einsatzleitung setzt dort Rufnamen, wechselt den Kanal am Gerät und sieht doppelte Rufnamen. Ein Wechsel von Kanal oder Zone erscheint als Vollbild mit altem und neuem Kanal, im Hintergrund als Meldung. Kanäle «nur am Funkgerät» haben weder Sprechtaste noch Konferenz noch Gastlink. Ohne Angaben bleibt alles wie zuvor; Druck, Verwaltung und Übernahme in die Planung gibt es in der Web-App.
- **Aufträge der Einsatzleitung** (nur neuer Server, Funktion «Aufträge» des Einsatztyps): Kartenknopf «Aufträge» mit Zähler der eigenen offenen Aufträge. Zugewiesene übernehmen (Status «Im Auftrag» setzt der Server), melden «Erledigt» mit Ergebnis und Rückmeldung oder «Kann nicht». Die Einsatzleitung erteilt Aufträge an Personen, Spezialrollen und Fahrzeuge, ohne Ort, mit einer Markierung oder mit einem Abschnitt am Gewässer (Anfang und Ende antippen, Uferseite in Fliessrichtung). Laufende Abschnitte liegen in der Farbe des Auftrags auf der Karte (offen gestrichelt), mit dem Kürzel auf halber Länge. Push «Auftrag» zeigt jede Meldung (erteilt, erinnert, erledigt), nicht nur die erste je Auftrag.
- **Ansicht «Anfahrt»** (nur neuer Server, Vorgaben der Organisation): öffnet nach dem Annehmen von selbst und zeigt bis zur Ankunft Gefahr, eigenen Auftrag, Ziel mit Ankunft und Reserve, Lage, Nachrichten, Kräfte und Vorbereitung. «Ich fahre»: grosse Knöpfe, Neues wird vorgelesen, Antworten nur mit Knopf oder Stimme; «Ich fahre mit»: alles offen, mit Tastatur. Am Steuer gilt die Regel der Organisation, im Ausland die strengere des Landes (nur im Stand, nur Vorlesen, nur Navigation); der Notruf und das Quittieren einer Gefahr sind nie gesperrt. Unter Android öffnet die Navigation auf Wunsch im geteilten Bildschirm. Antworten ohne Netz warten mit ihrem Zeitpunkt. Aufträge und Nachrichten lassen sich direkt in der Meldung beantworten; unter iOS auch in Push-Nachrichten des Systems (Kategorie `push_…` vom Server, Antwort über `AppDelegate.swift` und `pushAktionStart`), ausser am Steuer unter einer strengeren Regel. Die Einsatzleitung sieht je Person, ob sie unterwegs reagieren kann, und je Empfänger «Zugestellt», «Gesehen» und die Antwort; Aufträge haben auf Wunsch einen Treffpunkt.
- **Abfangplan** (nur Einsatzleitung, nur neuer Server, Funktionen «Abfangplan» und «Suchgebiet» des Einsatztyps): Kartenknopf «Abfangplan» mit den Stellen flussabwärts, Ankunft der Person (frühestens bis spätestens) und des Teams, Reserve und Ampel, dazu Marken auf der Karte. «Auftrag erteilen» füllt den Auftrag aus. Ändern sich Sichtung, Fliessgeschwindigkeit oder Drift, rechnet die App «Bereit bis» neu, solange die Einsatz-App der Einsatzleitung offen ist. Rechnung und Kennwert müssen gleich bleiben wie in der Web-App.
- **Übergabe der Einsatzleitung** (nur neuer Server): Es führt immer eine Person; wer es ist, steht in der Karte «Einsatzleitung» im ☰-Menü und bei den Einsatzkräften. Mit Leitungsrechten öffnet sie das Fenster «Einsatzleitung»: Leitung anbieten mit automatischer Zusammenfassung (Lage, Offenes, Risiken, Kräfte und Mittel) und Hinweis, ein Angebot durchgehen und übernehmen, rückfragen oder ablehnen, Stellvertretung benennen und eine externe Gesamtleitung vermerken. Bis zur Bestätigung leitet die bisherige Person. Die Stellvertretung übernimmt ohne Bestätigung, alle anderen mit Leitungsrechten nur im Notfall mit Häkchen; führt niemand, übernimmt man sofort. Ein Hinweis auf der Karte meldet Angebote, eine fehlende Antwort nach drei Minuten, einen Einsatz ohne Führung und den Schichtwechsel. Wer führt und den Einsatz verlässt, wird zuerst nach der Übergabe gefragt.
- **Führungsuhr und Pendenzen** (nur Einsatzleitung, nur neuer Server und Demo): Kartenknopf «Führung» mit der Zahl der Pendenzen. Die Uhr zählt bis zum nächsten Lagerapport und ist aus, bis die Einsatzleitung sie einschaltet (10, 20 oder 30 min oder der Takt der Organisation). Der Rapport ist aus der Lage vorausgefüllt und geht ins Einsatzlog, auf Wunsch auch als Nachricht an alle. Darunter steht, was liegen geblieben ist, mit den passenden Knöpfen, dazu eigene Pendenzen mit Erinnerung, die alle mit Leitungsrechten sehen. Abfangstellen und Ufer ohne Auftrag sowie geringe Suchqualität rechnet die App selbst. In den Nachrichten gibt es den Haken «Antwort verlangen»; Empfänger antworten mit «Verstanden» oder einer Nachricht an die Einsatzleitung. Das Einsatzlog selbst steht nur in der Web-App und im Demo.
- **Einsatzort** (nur neuer Server und Demo, Funktion «Einsatzort» des Einsatztyps): Adresse, Koordinaten, Punkt auf der Karte, eigener Standort oder Freitext, dazu Objekt und Zusatz; immer freiwillig. Vorschläge und die nächste Adresse zu einem Punkt liefert der eigene Server, eingetragen wird sie erst mit «Adresse übernehmen». Er steht unter dem Einsatzkopf und als Haus auf der Karte, «Navigieren» und das Ziel der Anfahrt führen dorthin, sonst zur LS. Setzen, ändern und entfernen kann ihn nur die Einsatzleitung. Beim Start liegt die LS am Einsatzort, bis man etwas anderes wählt, und die Meldung füllt sich im Standardformat der Organisation bzw. des Einsatztyps aus, bis man sie selbst ändert. «Adresse suchen» (☰ → Werkzeuge) zeigt eine Adresse nur auf dem eigenen Gerät. Mit einem älteren Server bleibt alles wie bisher.
- **Hochwasser** (nur neuer Server, Funktionen des Einsatztyps): Der Kartenknopf «Einsatzstellen» zeigt Einsatzstellen nach Dringlichkeit, die Personenbilanz und die Kontrollgebiete. Alle melden Stellen (Adresse aus dem Verzeichnis, der erste Tipp auf die Karte setzt den Standort, Personen und Tiere, auf Wunsch gleich mit einer Gefahr) und zählen ohne Namen, wer in Sicherheit ist, bleiben will oder vermisst wird. In Kontrollgebieten geht das Team Haus für Haus. Der Kartenknopf «Hochwasser» öffnet die überflutete Fläche mit Verlauf und Annahme, Pegelpunkte mit Ablesungen und Anstieg, Sperren und Gefahren; Fläche und Kontrollgebiete zeichnet nur die Einsatzleitung. Vor dem Navigieren weist die App auf Sperren hin. Kontakt mit verschmutztem Wasser ist ein Hinweis, nie eine Sperre. Meldungen, Zählungen, Ergebnisse und Ablesungen warten im Funkloch und zählen am Gerät schon mit. Den CSV-Export gibt es nur in der Web-App. Zum Üben gibt es das Demo-Szenario «Sarnen – Hochwasser».
- **Rangsystem** (nur neuer Server mit eingeschaltetem Rangsystem, nicht im Demo): Der Rang steht im eigenen Konto, bei den Einsatzkräften und in den Auswahllisten für Übergabe, Stellvertretung und Ablösung; bei der führenden Person steht im Menü das Kürzel. Einrückoptionen, Spezialrollen und Schichtposten zeigen den nötigen Rang («ab Rang …», je Einsatztyp). Für sich selbst sind zu hohe gesperrt, ausser mit Leitungsrechten oder bei einer Leitungsfunktion, solange niemand führt. Verlangt der Server eine Ausnahme, fragt die App nach und sendet dieselbe Anfrage mit der Bestätigung nochmals; beim Abbrechen ändert sich nichts. Ohne Netz vorgemerkte Aktionen fragen beim Nachsenden ebenfalls, bestätigt wird nie von selbst. Die Übernahme im Notfall geht immer ohne Rückfrage. Ist das Rangsystem aus oder der Server älter, lädt die App keine Ränge und zeigt nichts davon.
- **Ausbildungen als Voraussetzung** (nur neuer Server mit eingeschalteten Ausbildungen, nicht im Demo): Einrückoptionen und Spezialrollen zeigen die nötigen Ausbildungen je Einsatztyp («A, B» alle, «A / B» eine genügt). Fehlt mir eine oder ist sie abgelaufen, ist die Wahl gesperrt, mit denselben Ausnahmen wie beim Rang; auch ohne Netz zählt das Ablaufdatum. Bei den Einsatzkräften stehen die gültigen Ausbildungen, für die Einsatzleitung zudem, was für die Funktion fehlt. Übergabe, Stellvertretung und Ablösung weisen auf eine fehlende Ausbildung hin, Schichten, Reservationen, Material und Fahrten nennen sie mit den Angaben des Servers. Verlangt der Server eine Ausnahme, nennt die Rückfrage, was fehlt und seit wann; fehlt auch der Rang, steht beides in einer Frage. Vorgemerkte Aktionen und wartende Fahrten fragen wie beim Rangsystem erst beim Nachsenden.
- **Wetter auf der Karte** (nur neuer Server, Funktion «Unwetterwarnungen» des Einsatztyps bzw. «auch ohne Einsatz», und Demo mit erfundenem Wetter): «Ansicht» → «Wetter» blendet Regenradar, Blitzgebiete und Wind ein, mit Deckkraft und Legende; Wahl je Gerät, anfangs aus. Die Karte folgt der aktuellen Lage, unten links steht die Zeit der Daten, Veraltetes ist gelb, nach einer Stunde verschwindet es. «Verlauf und Prognose» geht sechs Stunden zurück und voraus: gemessen (blau), aus dem Radar berechnet für die nächste Stunde (grün), Stundenprognose (violett). **Wind:** gemessen als Zeichen an den Stationen (Zahl und Farbe = Böen in km/h, Spitze = wohin der Wind weht, Antippen zeigt Mittelwind, Höhe und Messzeit; von nahen Stationen bleibt die mit dem stärksten Wind), die Prognose als Farbfläche mit Pfeilen, neben dem Regen nur als farbige Pfeile; er gilt für die ganze Stunde und trägt in der Leiste seine eigene Zeit. Kennt der Server den Wind nicht, fehlt die Ebene. Abspielen beginnt bei der aktuellen Lage, nach einer Minute ohne Bedienung zeigt die Karte sie wieder. Ein Antippen der Zeit öffnet «Wetter am Einsatzort» mit Regen und Wind. Die Karte zeigt nie ein anderes Bild als angeschrieben, und aus dem Wetter entsteht nie ein Alarm. Rechnung und Texte (`inc/wetter_regeln.dart`, `inc/wind_regeln.dart`) sind dieselben wie in der Web-App.
- **Rückzugsalarm** (nur neuer Server, jeder Einsatztyp): Die Einsatzleitung löst über den Kartenknopf «Rückzug» «Alle aus dem Wasser» oder «Gebiet räumen» aus (2 s halten, Grund, Zusatz) und sieht, wer noch fehlt: per Funk bestätigen, nochmals alarmieren, ausweiten, aufheben. Alle anderen sehen ein Vollbild mit eigenem Ton (Wasseralarm) und Vibration, bis sie antworten; dieselben Antworten gibt es als Knöpfe in der Meldung. Das Gerät schweigt sofort nach der Antwort, im Funkloch wartet sie direkt hinter dem Notruf. Auf der Anfahrt steht der Alarm als oberste Gefahr und wird vorgelesen, dort genügt «Verstanden». Den Empfang meldet die App immer, auch wenn die Organisation die Zustellung sonst nicht erfasst. Pegel- und Unwetterwarnungen bieten den Rückzug an, lösen ihn aber nie aus. iOS zeigt bei gesperrtem Gerät die Systemmeldung statt des Vollbilds; ohne Freigabe für kritische Hinweise bleibt sie bei «Nicht stören» stumm.
- **Sicherungsdienst** (nur neuer Server): Der Kartenknopf «Posten» öffnet das Fenster mit dem eigenen Posten, allen Posten (auch auf der Karte), Betrieb, Grenzwerten, Zeitplan mit Zählkontrolle und Hilfeleistungen. «Ernstfall» (2 s halten) alarmiert alle im Dienst als zweiten Einsatz; wer dabei ist, nimmt an beiden teil und wechselt über das Band oben. Die Einsatzleitung verteilt die Kräfte und hebt einen Fehlalarm auf. Die Postenkontrolle «Alles in Ordnung?» erscheint als Vollbild und als Meldung mit Knopf. Ernstfall, Kontrolle, eigener Posten und Hilfeleistungen warten im Funkloch, der Ernstfall zusammen mit dem Notruf zuerst; die App verlangt dann das Funkgerät. Ein Sicherungsdienst startet nur aus seiner Planung. Zum Üben gibt es das Demo-Szenario «Limmatschwimmen».
- **Sicherungsdienst am Wasser** (nur neuer Server): Je nach eingeschalteten Funktionen kommen Boote mit Zone, Besatzung und freien Plätzen dazu, Strecke, Fahrrinnen, Ausstiegsstellen und Wassergebiet auf der Karte, Wind mit Verlauf (Station und Messung von Hand, km/h, kn oder m/s, gesendet wird immer in m/s) und die laufende Zählung. Ausgeschaltetes erscheint nirgends; die Einsatzleitung schaltet im Fenster «Posten» unter «Funktionen und Messstation». Fehlt ein aktueller Wert, steht «kein aktueller Wert» als Warnung. Zahlen, Messungen und die eigene Meldung «Zone leer» warten im Funkloch.
- **Räumung «Teilnehmende ans Ufer»:** löst nur die Einsatzleitung aus (Grund nötig, nur mit Netz) und beendet nur sie; die App räumt nie von selbst. Jeder Posten sieht seinen Auftrag und die nächste Ausstiegsstelle, zählt Aufgenommene und meldet seine Zone leer. Die Räumung ist nie der Rückzugsalarm: eigene Meldung, eigener Android-Kanal, Glocke statt Wasseralarm, gelb mit schwarzer Schrift statt rot. Laufen beide zugleich, geht unter Android der Ton des Rückzugsalarms vor; ist er beantwortet, klingelt die Räumung weiter. Zum Üben gibt es das Demo-Szenario «Seeüberquerung».
- **Suche am See** (nur neuer Server, Funktion «Suchgebiet»): Liegt die LS am See, gilt statt der Driftstrecke ein Suchkreis auf der Wasserfläche. Den Radius setzt die Einsatzleitung, er wächst nie von selbst; eine Drift durch den Wind rechnet die App nicht. «Richtung zeigen» schickt die Peilung des Handys (ohne Kompass von Hand), zwei Peilungen oder eine mit geschätzter Entfernung ergeben die letzte Sichtung, die die Einsatzleitung als LS übernimmt. Mit «Abgesuchte Strecken» zeigt die Karte Suchfelder von 50 × 50 m; die Einsatzleitung tippt sie an und meldet sie von Hand. Die Rechnung (`inc/see.dart`) ist dieselbe wie in der Web-App: `test/gemeinsam/suche-am-see.json` ist die Kopie der gemeinsamen Testfälle und ändert sich nur zusammen mit ihnen.
- **Ablösungen** (nur neuer Server, Funktion «Ablösungsplanung» des Einsatztyps): «Ich brauche eine Ablösung» bei «Mein Status» (ohne Statusmeldungen als eigene Karte), mit Zurücknehmen. Für die Einsatzleitung Kartenknopf «Ablösungen» mit Zähler: Teilnehmende nach Dringlichkeit, Vorschläge des Servers, jetzt ablösen (nur durch Teilnehmende) oder planen, laufende Aufträge mitgeben, absagen, passende Personen nachbieten (nur bei Einsatztypen mit Einzelpersonen). Wer leitet, wird übergeben statt abgelöst. Belastungszeiten sehen nur die Einsatzleitung und die Person selbst. Gruppen bietet man im Reiter «Leitung» nach (Karte «Aufgebot»), Partnerorganisationen am neuen Server in der Web-App.
- **Material** (nur neuer Server, nicht im Demo): Kartenknopf «Material» im laufenden Einsatz für Teilnehmende und die Einsatzleitung: was in den Fahrzeugen fehlt und warum (ausgeliehen an, Prüfung fällig, gesperrt …), «Bitte mitbringen» (eigenes ausgeliehenes Material), für die Einsatzleitung wer was ausgeliehen hat, und Meldungen zu Verlust, Schaden oder Verbrauch (stehen im Einsatzlog). Ohne Einsatz öffnet die Karte «Mein Material» im ☰-Menü eine eigene Seite: eigene Ausleihen und Zuteilungen (zurückgeben mit Zustand, um 7 Tage verlängern), Reservationen (stornieren), Katalog mit Verfügbarkeit im Zeitraum (reservieren bzw. beantragen) und den QR-Code eines Gegenstands (Kamera oder Inventar-Nr.: was es ist, wo es hingehört, selbst ausleihen oder zurückgeben). Die Brücke reicht die Antworten der neuen API unverändert durch (Kennungen als GUID, Zeiten ISO 8601), es gibt kein Gegenstück in der PHP-Version.
- **Schichten** (nur neuer Server mit dem Modul «Planungen», nicht im Demo): Bei Planungen mit Schichten zeigt der Übungsplan im ☰-Menü «Schichten ansehen» statt «Ich nehme teil»: freie Plätze je Posten ohne Namen, anmelden, wechseln, abmelden, Warteliste und die Rückmeldung «Kann», «Wenn nötig» oder «Nein». «Meine Schichten» (Karte im Menü, auch in einem laufenden Sekundäreinsatz, und nach dem Antippen der Meldung) zeigt Zeit, Posten, Treffpunkt, Aufträge, Funk, Abbruchkriterien und den veröffentlichten Plan mit Karte. «Bestätigen», «Kann nicht» und «Ich bin da» (ab zwei Stunden vorher) sind für Handschuhe gross. Ohne Netz gilt der letzte Stand mit Zeitangabe. Steht ein Alarm auf der Karte, schliesst sich die Seite. Schichtpläne erstellt und verwaltet die Leitung in der Web-App.
- **Material mit NFC-Tags** (nur neuer Server mit dem Modul «Material», nicht im Demo): Ein NFC-Tag am Gegenstand oder am Lagerfach trägt dieselbe Adresse wie der QR-Code, nie Namen oder Personen. «NFC-Tag lesen» auf «Mein Material» öffnet den Gegenstand oder das Fach (Mengen, Einzelstücke, Soll-Beladung). Wer Material verwalten, ausgeben oder prüfen darf, sieht die Karte «Materialverwaltung»: ausgeben, zurücknehmen, prüfen, Inventur, Mengen am Fach buchen, jeweils mit Tag, QR-Code oder Inventar-Nr. «NFC-Tags beschreiben» prüft Platz und Schreibschutz, fragt vor dem Überschreiben, liest zur Kontrolle zurück und sperrt den Tag auf Wunsch (Vorgabe aus, endgültig). Antippen allein bucht nie; ein Alarm schliesst die Materialseiten. Unter Android öffnet ein Tag die App auch, wenn sie geschlossen ist; auf dem iPhone öffnet er die Web-App, deren Knopf «In der App öffnen» hierher führt (`swiftwaterrescue://material?adresse=…`). Die App sucht dazu das Konto mit gleichem Server und gleicher Organisation; ohne Konto fragt sie den Server nicht an. Geeignet sind NTAG213, NTAG215 und NTAG216.
- **Reservationen** (nur neuer Server mit dem Modul «Fahrzeuge» oder «Material», nicht im Demo): Karte im ☰-Menü und Ziel der Meldungen zur eigenen Fahrzeugreservation: Fahrzeuge und Material für einen freien Zweck, eine Planung oder eine Schicht reservieren bzw. beantragen (Planungen nur für ihre Leitung), eigene Reservationen stornieren, um Absprache bitten und der Belegungsplan als Tagesliste. Hat die Organisation das Reservieren für freie Zwecke ausgeschaltet, steht das dort. Freigaben erteilen die Verantwortlichen in der Web-App.
- **Vorwarnungen ohne Einsatz** (nur neuer Server, nicht im Demo): Der Server beobachtet Pegel, Abfluss und Unwetter und meldet still. Antippen der Meldung öffnet die laufenden Vorwarnungen; ohne Einsatz stehen sie auch als Zeile auf der Karte. «Ich bin bereit» oder «Heute nicht verfügbar» ist freiwillig, nochmals tippen nimmt die Antwort zurück. Eigene Vorwarnungen (im Web eingerichtet) tragen «persönlich» und kommen ohne Antwort. Im Profil lassen sich die Vorwarnungen der Organisation abschalten.
- **Mitteilungen** (nur neuer Server, nicht im Demo): Organisatorisches der Organisation lesen und auf Wunsch «Zur Kenntnis genommen» melden, ohne Antworten. Offene stehen ohne Einsatz zuoberst im ☰-Menü; Antippen der Meldung öffnet die Seite. Die Meldung ist immer leise, sagt nur «Neue Mitteilung» und erscheint bei offener App nicht (bei einem Server ohne Glocke nur dann nicht, wenn man an einem Einsatz teilnimmt oder ein Alarm ansteht). Im Profil lässt sie sich abschalten, sofern die Organisation es zulässt.
- **Benachrichtigungen** (nur neuer Server, nicht im Demo): Was nicht dringend ist (Massnahmen, Mitteilungen, Sitzungen, Schichten, Fahrzeuge, Material usw.), sammelt die Glocke im ☰-Menü: ohne Einsatz in der Kopfzeile, im Einsatz unter «⋯». Die Liste zeigt die letzten 90 Tage, Antippen öffnet die passende Seite der App oder des Servers. Bei offener App erscheint dafür keine Meldung, nur die Zahl ändert sich. Der ☰-Knopf trägt ohne Einsatz blau die Anzahl Ungelesener, im Einsatz rot die Summe der Zahlen an den Reitern. Wartet in einem anderen aktiven Konto etwas, trägt das Wechselsymbol im Menü einen Punkt (nur ohne Einsatz), und die Kontenliste nennt die Anzahl je Konto. Im Profil und unter «Einstellen» wählt man je Bereich, wofür zusätzlich eine Meldung aufs Handy kommt; ein älterer Server kennt nur den Schalter der Mitteilungen.
- **Verfügbarkeitsanfragen** (nur neuer Server, nicht im Demo): Fehlen der Organisation in einer Zeit Leute, fragt sie an. Antippen der Meldung öffnet die Antwortseite, dieselbe Karte «Bist du verfügbar?» steht im Profil vor den Abwesenheiten: «Ja, ganze Zeit», «Ja, teilweise …» (Zeitraum innerhalb der Anfrage) oder «Nein». Ein Nein lässt sich noch ändern, eine Zusage nicht. Bei einer Zusage nimmt der Server den Zeitraum aus den eigenen Abwesenheiten aus. Jede Anfrage erscheint als eigene Meldung, auch bei offener Einsatz-App. Dasselbe gilt für die übrigen Hinweise, die nur über Push kommen (Material, Fahrzeug, Dokument, Unwetter, Testalarm …).
- **Stellvertretung in der Abwesenheit** (nur neuer Server, nicht im Demo): Wer für Fahrzeuge, Materialkategorien oder Budgetpositionen verantwortlich ist, wählt beim Erfassen der Abwesenheit, wer vertritt und ob nur Fälliges übergeht. Name und Stand («Angefragt», «Zugesagt», «Abgelehnt») stehen danach bei der Abwesenheit. Die gefragte Person antwortet im Profil unter «Ich vertrete» (ohne Vertretung unsichtbar) oder auf der Seite «Stellvertretungen», die nach dem Antippen der Meldung und von der Glocke aus aufgeht; dort steht auch, was in der eigenen Abwesenheit erledigt wurde. Offene Punkte und die Übersicht der Organisation öffnen sich in der Webansicht bzw. gibt es nur im Web.
- **Nachsorge** (nur neuer Server, nicht im Demo, sofern die Organisation sie verwendet): Beim Beenden eines Einsatzes fragt ein anfangs leeres Feld, ob er belastend war. Bis 30 Tage danach kennzeichnen Teilnehmende ihn oder eine Schicht auf der Seite «Nachsorge»; die Leitung sieht dort Termine und Anfragen von Partnerorganisationen und nimmt Kennzeichnungen zurück. Die Seite «Unterstützung» zeigt die Kontakte der Organisation mit Telefon, E-Mail und Website. Zwei leise Meldungen führen auf diese Seiten. Die App protokolliert und speichert davon nichts auf dem Gerät.
- **Fahrzeugdisplay** (nur neuer Server mit dem Modul «Fahrzeugdisplay», nicht im Demo): **CarPlay** zeigt Alarm, Auftrag, Gefahr, Ziel mit Navigation, Nachrichten zum Anhören, Funk, Kräfte und Schicht, auch wenn das Handy gesperrt ist und die App nur im Auto läuft. Texte von Nachrichten stehen nie auf dem Display, sie werden vorgelesen; es gilt die strengere Regel aus Handy, Land und Vorgabe der Organisation. **Android Auto** erhält Nachrichten, Aufträge und Rückzugsalarm als eine Unterhaltung je Einsatz (`MessagingStyle`); kurze Antworten («Übernehmen», «A3 übernehmen», «Verspätet 10 Minuten») wertet die App selbst aus, freier Text geht nur hinaus, wenn die Organisation das erlaubt. Der Alarm trägt am Handy, in CarPlay und auf dem Sperrbildschirm die Knöpfe «Annehmen», «Komme später» und «Komme nicht», die Totmann-Rückfrage «Alles in Ordnung»; ohne Netz bleiben sie vorgemerkt. Unter iOS steht der laufende Einsatz als **Live-Aktivität** auf dem Sperrbildschirm und im Dashboard von CarPlay, ohne Namen. Fünf Einstellungen stehen im Profil unter «Fahrzeugdisplay».
- **Notfallkontakte** (nur neuer Server, nicht im Demo): Im Profil erfasst man freiwillig höchstens drei Personen, gültig in allen eigenen Organisationen, und sieht jeden Abruf mit Zeit, Name und Grund; einmal im Jahr fragt die App nach. Bei den Einsatzkräften ruft man sie im Einsatz mit dem Recht dazu oder als Einsatzleitung (sofern die Organisation es erlaubt) ab: zuerst den Grund wählen, dann anrufen; nach 5 Minuten verschwinden sie. Die Kontakte kommen erst mit dem Abruf vom Server und bleiben nie auf dem Gerät, ohne Netz geht der Abruf also nicht.
- **Beinahe-Unfall melden** (nur neuer Server, nicht im Demo): Im Menü, im Einsatz nur unter «⋯», meldet man, was fast schiefging, mit höchstens drei Fotos und ab Werk ohne Namen. Danach erscheint einmal ein Code. Mit ihm zeigt «Schon gemeldet?» später Stand, Rückfragen und Ergebnis und nimmt Antworten an. Darunter stehen die Erkenntnisse aus früheren Meldungen. Die App speichert weder Meldung noch Code und merkt ohne Netz nichts vor, weil Zeit und Inhalt verraten könnten, wer gemeldet hat. Schliesst ein Alarm die Seite, bleiben Eingabe und Code nur im Arbeitsspeicher bis zum nächsten Öffnen.
- **Uferseiten der abgesuchten Strecken:** Die Absuche rechnet je Ufer in Fliessrichtung wie die Web-App (`inc/swept.dart`): Ein Standort zählt für das Ufer, auf dem er liegt, nahe der Gewässerachse für beide; der Anteil zählt je Ufer die Hälfte. Die Karte zeigt je Ufer das halbe Band, das Wasser als Linie auf der Achse. Das Info-Blatt eines Abschnitts nennt den Stand je Seite; die Einsatzleitung markiert alle Seiten oder eine einzelne (Schlüssel `Weg:Nummer:l|r|w`). Erledigte Aufträge, deren Abschnitt als abgesucht gilt, zählen für ihre Seiten.
- **Gefahrenkataster** (nur neuer Server, Funktion «Feste Standorte»): Feste Standorte können als Gefahr oder Zugang am Gewässer beurteilt sein, in Stufen nach einer Messstation. Die Karte hebt hervor, was beim jetzigen Messwert gefährlich ist, und zeigt nicht Beurteiltes blass; das Blatt nennt Stufen, Fotos, Ufer und Kontrolldatum. «Ungefährlich» gibt es nicht. Ohne Messwert oder wenn er älter als 60 Minuten ist, gilt die strengste Stufe; das Gerät rechnet selbst, damit das auch ohne Verbindung stimmt. Die Flussdistanz warnt vor Stellen am Weg, der Abfangplan kennzeichnet nicht benutzbare Zugänge und schlägt Gefahren nie als Posten vor. Ohne laufenden Einsatz schlägt man mit langem Druck auf die Karte, im Menü oder aus eigenen Fotos der letzten Einsätze eine Stelle vor; sie erscheint erst nach der Freigabe durch die Verwaltung, den Stand zeigt das Menü. Vorschaubilder liegen für unterwegs verschlüsselt auf dem Gerät. Die Regeln (`inc/gefahrenkataster_regeln.dart`) sind dieselben wie in Server und Web-App: `test/gemeinsam/stellenbeurteilung.json` ist die Kopie der gemeinsamen Testfälle und ändert sich nur zusammen mit ihnen.
- **Suchqualität** (nur neuer Server, Funktion «Abgesuchte Strecken»): Beim Erledigen eines Auftrags mit Abschnitt fragt die App freiwillig nach Sicht, Methode, Tempo und «Stellen nicht einsehbar» (`inc/suchangaben.dart`); das Tempo schlägt sie aus der eigenen Spur vor, auch mit Punkten aus dem Funkloch. In der Ansicht «Anfahrt» fragt sie nichts. Gibt der Server eine Bewertung frei, färbt die Karte die abgesuchten Strecken nach den Stufen der Organisation, mit Legende und bei unbestätigten Werten mit dem Hinweis «Werte nicht bestätigt»; Prozentwerte zeigt sie nie. Die Rechnung (`inc/suchqualitaet.dart`) ist dieselbe wie in Server und Web-App: `test/gemeinsam/suchqualitaet.json` ist die Kopie der gemeinsamen Testfälle und ändert sich nur zusammen mit ihnen.
- **Fahrten und Schäden** (nur neuer Server, nicht im Demo): Die Karte «Fahrten» im ☰-Menü (ohne Einsatz) öffnet eine eigene Seite: «Bist du gefahren?» beantworten (ja, mitgefahren, jemand anders), Fahrt starten, abschliessen und nachtragen, QR-Code am Fahrzeug scannen, eigene Fahrten korrigieren und Schäden mit Fotos melden. Zählerstand am Beginn, Zunahme und Ende rechnen sich gegenseitig; unplausible Stände, Korrekturbuchungen und fehlende Ausbildung fragen einzeln nach. Ohne Netz warten Fahrten, Antworten und Schäden verschlüsselt auf dem Gerät. Vor einem neuen Versuch sieht die App auf dem Server nach, ob der frühere doch ankam. Eine ohne Netz gestartete Fahrt geht erst mit dem Abschluss hinaus. Nur Scannen und Zustimmen brauchen Netz.
- **Fahrten ausserhalb von Einsätzen erkennen:** nur, wenn die Organisation es erlaubt und die Person auf der Seite «Fahrten» zustimmt. Sieht das Betriebssystem das Beacon eines Fahrzeugs, misst `fahrtwache.dart` kurz mit (Android: `BeaconReceiver` startet den Vordergrunddienst, iOS: Region Monitoring und «Significant Location Change»); fährt niemand los, wartet sie immer länger bis zum nächsten Versuch (2 bis 15 min). Beginn ab 25 km/h (Boote 7 km/h), Ende nach 3 min Stillstand oder wenn das Beacon weg ist. Gesendet werden Beginn, Ende, Strecke, Fahrzeit und die Ortschaften (Abfrage bei geo.admin.ch, auf etwa 1 km gerundet), keine Wegpunkte; der Weg wird auch auf dem Gerät nicht abgelegt. Braucht den Standort «Immer», unter Android in der Regel auch die Ausnahme von der Akku-Optimierung. Zum Testen: Beacon ins Auto legen, zustimmen, App schliessen, mindestens 500 m fahren und 3 min stehen bleiben.
- **Fahrzeuge (Issue #177):** Beacons der Fahrzeuge (iBeacon) erkennt `beacon.dart` über das Plugin `sw_sys`: im Einsatz kurze Scans, deren Ergebnis mit der Standortmeldung mitgeht; ausserhalb von Einsätzen (nur mit Zustimmung im Profil) sucht das Betriebssystem selbst (Android: Scan über `PendingIntent` mit Hardware-Filter, iOS: Region Monitoring, braucht Standort «Immer»). Android fragt dafür «Geräte in der Nähe» (`BLUETOOTH_SCAN`) an, iOS nutzt CoreLocation ohne eigene Bluetooth-Berechtigung. Zum Testen ohne Beacon genügt ein zweites Handy, das ein iBeacon sendet (z. B. «Beacon Simulator»).

| | Android | iOS |
|---|---|---|
| Abfrage bei geschlossener App | Vordergrunddienst «Bereit für Alarme», alle 10–60 s (eingestelltes Intervall; im Einsatz höchstens 15 s, ausserhalb bei tiefem Akku doppelt so lang, höchstens 60 s), auch nach einem Neustart; nur ohne Push, im Einsatz oder mit «Immer im Hintergrund abfragen» (Issue #179) | nicht möglich (iOS erlaubt es nicht) |
| Push (optional, Firebase Cloud Messaging) | Hauptweg, weckt das Gerät auch im Ruhezustand; mit Push läuft der Dienst (und seine dauerhafte Meldung) nur noch im Einsatz | einziger Weg bei geschlossener App |
| Kritischer Alarm trotz «Nicht stören» | nach Erlaubnis in den Einstellungen der App | als «Kritischer Hinweis» nach Erlaubnis beim ersten Start (Freigabe von Apple liegt vor) |

In den Einstellungen der App gibt es dazu Folgendes:
- Abfrageintervall
- «Immer im Hintergrund abfragen» (Android, Standard aus: mit Push nur ohne dauerhafte Meldung)
- Benachrichtigungen
- «Nicht stören» umgehen
- Ausnahme von der Akku-Optimierung (sonst kann Android den Dienst anhalten)
- Standort («Immer zulassen», Stand: immer, nur während der Nutzung, nicht erlaubt)

## Aufbau (`lib`)

| Datei | Inhalt |
|---|---|
| `main.dart` | Start (öffnet das zuletzt verwendete Backend, Issue #166), Navigation, Abfrage bei offener App (iOS, Android ohne Dienst) |
| `home.dart` | Kontenliste, Anmeldung, Einstellungen |
| `einladung.dart` | Einladungslink der Organisation lesen, QR-Code scannen |
| `inc/store.dart` | Einsatz-App: Zustand, Polling `incident/state` (4 s), Aktionen, Ansicht; Teil-Dateien (`part`, Extensions auf `IncStore`): `store_hydro.dart` Pegel und Fliessgeschwindigkeit, `store_alarm.dart` Alarme, Hinweise, Notruf, `store_pos.dart` Suchgebiet und Standort teilen, `store_rueckzug.dart` Rückzugsalarm (Stand, Ton, Antworten), `store_see.dart` Suche am See (Seeflächen, Peilungen, Suchfelder) |
| `ausgang.dart`, `standort_puffer.dart` | Funkloch: Notruf, Annehmen, Status und Quittieren bleiben bei einem vorübergehenden Fehler vorgemerkt (`ausgang_<id>`, Notruf und Ernstfall zuerst, dann die Antwort auf einen Rückzugsalarm, höchstens 24 h) und gehen bei jedem Polling erneut hinaus; Standorte, die nicht durchgehen, werden mit Zeit gemerkt (`pospuffer_<id>`, höchstens 500, alle 10 s) und auf dem neuen Server über `incident/location/batch` nachgetragen |
| `inc/map_page.dart` | Kartenseite: Zustand, Startansicht, Punktwahl/Bereich zeichnen, `build`; Teil-Dateien (`part`, Extensions auf `_IncPageState`): `map_page_info.dart` Info-Blatt und Personeninfo, `map_page_layers.dart` Ebenen, `map_page_bar.dart` Fenster «Ansicht», Kartenknöpfe, Kopfzeile, Seitenfenster, `map_page_alarm.dart` Alarm-Vollbild, `map_page_pw.dart` Passwort ändern. Felder, Overrides und `MapCtl` bleiben in der Klasse; Extensions rufen `_upd` statt `setState` (bzw. in `IncStore` `_changed` statt `notifyListeners`), da diese `@protected` sind |
| `inc/menu.dart` | ☰-Menü mit Registern, Einsatz starten, vorbereitete Übungen |
| `inc/people.dart`, `msgs.dart`, `res.dart`, `pois.dart`, `rd.dart` | Seitenfenster Einsatzkräfte, Nachrichten, Rettlinge (mit «LS setzen»), Markierungen & Bereiche (mit festen Standorten), Flussdistanz |
| `inc/tasks.dart`, `inc/store_task.dart` | Aufträge der Einsatzleitung: Seitenfenster «Aufträge» (übernehmen, «Erledigt» mit Ergebnis, «Kann nicht»; Einsatzleitung: erteilen, ändern, erinnern, abbrechen), Abschnitt am Gewässer über das Netz der Flussdistanz, Zeile im Fenster «Einsatzkräfte», Meldung bei offener App |
| `inc/anfahrt.dart`, `inc/store_anfahrt.dart`, `inc/anfahrt_regeln.dart`, `inc/anfahrt_leitung.dart` | Ansicht «Anfahrt»: Oberfläche, Zustand und Aktionen, Regeln am Steuer und Fahrterkennung (ohne Oberfläche), Sicht der Einsatzleitung (Marken, Zustellung) |
| `sprache.dart` | Vorlesen (`flutter_tts`, nur Stimmen auf dem Gerät) und Spracheingabe (`speech_to_text`) |
| `zustellung.dart`, `note_aktion.dart` | «Zugestellt» und «Gesehen» melden, Knöpfe in den Meldungen («Auftrag übernehmen», «Kann nicht», «Verstanden») |
| `auto/` | Fahrzeugdisplay: Seiten für CarPlay ohne Oberfläche (`auto_modell.dart`, `auto_seiten.dart`) und ihre Anzeige (`carplay.dart`), Unterhaltungen für Android Auto (`unterhaltung.dart`), gesprochene Befehle (`sprachbefehl.dart`), Rangfolge beim Vorlesen (`hinweise.dart`), Live-Aktivität (`live.dart`), Einstellungen (`auto_stand.dart`) |
| `inc/abfang.dart`, `inc/abfang_calc.dart`, `inc/store_abfang.dart` | Abfangplan: Fenster und Entwurf des Auftrags, Rechnung (ohne Oberfläche), Fahrzeiten und Neuberechnung der Fristen |
| `inc/gefahrenkataster.dart`, `inc/gefahrenkataster_regeln.dart`, `inc/gefahrenkataster_fotos.dart` | Gefahrenkataster: Blatt, Vorschlag und Karte im Menü; Beurteilung und Warnungen am Weg (ohne Oberfläche); Aufbereitung neuer Fotos und Vorschaubilder auf dem Gerät; Routen `kataster/*` der Brücke |
| `inc/einsatzort.dart`, `inc/einsatzort_regeln.dart` | Einsatzort: Adressfeld mit Vorschlägen, Karte im Menü, Seite zum Ändern, Adresssuche; Regeln zu Punkt und LS und die Meldung im Standardformat (ohne Oberfläche); Routen `incident/ort`, `adresse/suchen` und `adresse/naechste` der Brücke |
| `inc/rueckzug.dart`, `inc/rueckzug_regeln.dart`, `rueckzug_merker.dart` | Rückzugsalarm: Vollbild, Band, Halteknopf und Fenster der Einsatzleitung; Regeln und Bezeichnungen (ohne Oberfläche); Merker der eigenen Antwort, damit App, Überwachung und Meldungsknöpfe sofort schweigen; Routen `incident/rz/*` der Brücke |
| `inc/dienst.dart`, `inc/dienst_regeln.dart`, `inc/store_dienst.dart`, `demo_dienst.dart` | Sicherungsdienst: Band, Fenster «Posten» und Kartenebene; Regeln und Bezeichnungen (ohne Oberfläche); Zustand und Aktionen; Demo mit Dienst und Ernstfall als zwei Einsätzen; Routen `incident/dienst/*` der Brücke |
| `inc/dienst_wasser.dart`, `inc/wasser_regeln.dart` | Sicherungsdienst am Wasser: Teile des Fensters «Posten» (Räumung, Zählung, Wind und Messung, Richtung zeigen, Einstellungen) und Windanzeige der Karte; Regeln, Einheiten und Bezeichnungen (ohne Oberfläche) |
| `inc/see_fenster.dart`, `inc/see.dart` | Suche am See: Fenster, Suchkreis, Suchfelder und Peilungen auf der Karte; Rechnung (ohne Oberfläche); Routen `geo/seen`, `incident/peilung` und `incident/suchradius` der Brücke |
| `inc/alarmfrage.dart`, `inc/alarmfrage_regeln.dart`, `inc/store_alarmfrage.dart` | Rückfrage an die Einsatzleitung bei einem weiteren Alarm: Karte mit Restzeit und zwei Antworten, Regeln (ohne Oberfläche), Ton und Antwort; Stand `af` in `incident/state` und Route `incident/af/answer` der Brücke |
| `inc/uebergabe.dart`, `inc/uebergabe_regeln.dart` | Führung und Übergabe der Einsatzleitung: Fenster, Hinweis auf der Karte, Karte im Menü und Frage beim Verlassen; Regeln, Texte der Zusammenfassung und Gerätewerte (ohne Oberfläche); Routen `incident/lead/*` der Brücke |
| `inc/raenge.dart`, `neu/rangfrage.dart` | Rangsystem: Ränge, Mindestränge, Sperren und Texte (Route `ranks` der Brücke); Rückfrage zu einer Ausnahme, welche die Brücke für alle schreibenden Anfragen stellt |
| `inc/ausbildungen.dart`, `neu/ausbildungsmangel.dart` | Ausbildungen als Voraussetzung: Bedarf der Funktionen, eigene und fremde Ausbildungen, Hinweise (Route `quals` der Brücke); was fehlt, mit Ablaufdatum und Text der Rückfrage |
| `inc/abloesung.dart` | Ablösungsplanung: eigene Meldung, Fenster «Ablösungen» der Einsatzleitung, Reihenfolge und Texte zum Stand; Routen `incident/relief/*` der Brücke |
| `inc/fuehrungsuhr.dart`, `inc/fuehrungsuhr_regeln.dart`, `inc/suchstrecken.dart` | Führungsuhr, Lagerapport und Pendenzen: Fenster «Führung»; Regeln, Texte und Gerätependenzen (ohne Oberfläche); zusammenhängende Strecken mit gleichem Suchstand; Routen `incident/cmd/*` und `incident/message/answer` der Brücke |
| `inc/material.dart`, `inc/mein_material.dart` | Material: Seitenfenster «Material» im Einsatz (Fehlendes, Bitte mitbringen, Ausgeliehen, Meldungen), Seite «Mein Material» mit Katalog, Reservationen und Scan des QR-Codes; Routen `material/*` der Brücke |
| `inc/materialverwaltung.dart`, `inc/material_inventur.dart`, `inc/material_ort.dart`, `inc/material_tags.dart`, `inc/material_basis.dart` | Materialverwaltung mit NFC-Tag, QR-Code oder Inventar-Nr.: Ausgabe, Rücknahme, Prüfung; Inventur; Lagerfach mit Buchen; Tags beschreiben; Gemeinsames (Leser, Kurzliste, Rechte) |
| `nfc.dart`, `materiallink.dart`, `materialstart.dart` | NFC-Tags lesen, beschreiben und sperren (Gerät hinter `Nfc`, in Tests ersetzt); Adresse eines Materials prüfen und Konto finden; Start aus Tag oder Link (Kanal `ch.swiftwaterrescue/material` im Plugin `sw_sys`) |
| `fahrten.dart`, `inc/fahrten.dart`, `inc/schaden.dart` | Fahrten und Schäden: Rechenregeln und Puffer ohne Netz (`fahrten_<id>`, Fotos in `fpq_<id>`), Seite «Fahrten» mit Formular, Schaden melden; Routen `trips/*` und `damage/*` der Brücke |
| `fahrtwache.dart` | Fahrten ausserhalb von Einsätzen über Beacons erkennen (mit Zustimmung), fertige Meldungen warten in `fahrterk_<id>` |
| `inc/hydro.dart` | Pegel & Abfluss (Issue #165): Messstationen auf der Karte, Seitenfenster «Messstationen», Menükarte, Auswahl im Profil |
| `inc/voice.dart` | Funk (Issue #113): Durchsagen aufnehmen (`record`, AAC) und abspielen (`just_audio`), Mithören, Nachsenden, Live-Konferenz über LiveKit (`livekit_client`), Seitenfenster «Funk», Sprechtaste auf der Karte, Leitung (Kanäle, Links für Externe), Profil-Karte |
| `inc/vorwarnung.dart` | Vorwarnung ohne Einsatz: laufende Vorwarnungen als Zeile auf der Karte und als Seite mit Antwort, Schalter im Profil; Routen `vorwarn/laufend`, `vorwarn/antwort` und `vorwarn/erhalten` der Brücke |
| `inc/schichten.dart` | Schichten: Seite einer Planung und «Meine Schichten» mit Karte des Einsatzplans, letzter Stand ohne Netz (`schichten_<id>`); `AlarmSchliesst` schliesst Seiten bei einem Alarm; Routen `shift/*` der Brücke |
| `inc/sicherheitsmeldung.dart` | Beinahe-Unfall melden, eigene Meldung mit dem Code nachsehen und beantworten, Erkenntnisse; Karte im Menü; Routen `sicherheit/*` der Brücke |
| `inc/reservationen.dart` | Reservationen: eigene, Formular für Fahrzeuge und Material, Belegungsplan; Routen `res/*` der Brücke |
| `inc/benachrichtigungen.dart` | Glocke: Anzahl Ungelesener, Liste nach Tagen, Ziel eines Eintrags, Wahl der Meldungen je Bereich; Routen `hinweise` und `hinweise/*` der Brücke |
| `inc/mitteilungen.dart` | Mitteilungen der Organisation: Hinweis und Karte im Menü, Leseseite mit «Zur Kenntnis genommen», Schalter für die Meldung im Profil; Routen `news` und `news/*` der Brücke |
| `inc/massnahmen.dart` | «Meine Massnahmen»: Karte im Menü, Liste und Rückmeldung (erledigt mit Fotos, zur Prüfung, mehr Zeit, zurückgeben), auch nach dem Antippen des Hinweises; Routen `massnahmen` und `massnahmen/rueckmelden` der Brücke |
| `inc/terminumfragen.dart` | Offene Terminumfragen: Karte im Menü, Liste und Antwort je Termin («Ja», «Wenn nötig», «Nein»), auch nach dem Antippen des Hinweises; Routen `terminumfragen` und `terminumfragen/antwort` der Brücke |
| `inc/rundgang.dart`, `inc/rundgang_ablage.dart` | «Meine Rundgänge» der Rekognoszierung: Karte im Menü, Liste, Rundgang mit Kontrolle der Stellen, auch aus dem Kalender der Webansicht (`inc/web.dart`); letzter Stand und Vergleichsfotos ohne Netz (`rundgaenge_<id>`, `rgbild_<id>`), eigene Warteschlange bis 14 Tage (`ausgang_rundgang_<id>`, Fotos in `rgq_<id>`); Routen `rundgaenge`, `rundgang` und `rundgang/kontrolle` der Brücke |
| `inc/verfuegbarkeit.dart` | «Bist du verfügbar?»: Verfügbarkeitsanfragen der Organisation beantworten, im Profil und als Seite nach dem Antippen der Meldung; Routen `avail/requests` und `avail/answer` der Brücke |
| `inc/nachsorge.dart` | Nachsorge: Rückfrage beim Beenden, Seiten «Nachsorge» und «Unterstützung», Karte im Menü; Routen `nachsorge/*` und `unterstuetzung` der Brücke |
| `inc/notfallkontakte.dart` | Notfallkontakte: eigene Kontakte mit Abrufen, Karte im Profil, Hinweis im Menü, Abruf mit Grund bei den Einsatzkräften; Routen `notfall/*` der Brücke |
| `inc/funkplan.dart`, `inc/funkplan_regeln.dart` | Funkplan: Ansicht im Fenster «Funk», Zeile je Kanal, Anzeige unter der Sprechtaste; Regeln, Vergleich und Merker für den Kanalwechsel (`funkgeraet_<id>`, gemeinsam mit der Überwachung); Routen `incident/voice/device` und `incident/voice/callsign` der Brücke |
| `inc/prefs.dart` | Profil (Konto, Alarmierung, Anzeige, Pegel & Abfluss, Funk, AI-Assistent, Rechtliches) |
| `inc/area.dart` | Suchgebiet entlang des Gewässers, Gewässernetz über `overpass` (mit Rückfall im Gerät) |
| `inc/ctx.dart`, `inc/util.dart` | gemeinsame Bausteine (Karten, Dialoge, Navigation, Koordinaten) |
| `demo_szenario.dart` | Demo-Szenarien: liest `assets/demo/*.json` und berechnet den Ablaufplan (gleich wie `szenario.ts` im Web) |
| `inc/stellen*.dart`, `inc/kontrolle*.dart`, `inc/hochwasser*.dart`, `inc/flaeche.dart`, `inc/sperren.dart`, `inc/gefahren.dart`, `inc/pegelpunkte.dart`, `inc/store_hochwasser.dart`, `neu/bruecke_hochwasser.dart`, `demo_hochwasser.dart` | Hochwasser: Fenster «Einsatzstellen» und «Hochwasser», Kartenebenen, Regeln (ohne Oberfläche); Zustand und Aktionen; Routen `incident/hw/*` der Brücke; Demo |
| `demo.dart`, `demo_ui.dart` | Demo-Modus: simuliertes Backend (`Api.call` für `demoBase`), Einstieg in der Kontenliste, Kennzeichnung und Steuerung; Symbole aus `assets/sym` |
| `track.dart` | Standort im Einsatz teilen, solange die Einsatz-App nicht im Vordergrund ist |
| `accounts.dart` | Konten im sicheren Speicher (Keychain bzw. verschlüsselt) |
| `monitor.dart` | Abfrage `incident/state` je Konto, meldet Neues; nächstes Intervall (`naechsteAbfrage`) |
| `ortung.dart`, `akku.dart` | Adaptive Ortung und Abfrage nach Bewegung, Überwachung und Akkustand; Akkustand des Geräts (`battery_plus`) |
| `notify.dart` | Benachrichtigungen, Kanäle je Alarmstufe, eigener Kanal für die Räumung |
| `service.dart` | Android-Vordergrunddienst, nur wenn nötig (`serviceNeeded`); während einer Funk-Konferenz mit Typ `microphone` |
| `push.dart` | Firebase Cloud Messaging (optional) |
| `sys.dart` | Akku-Optimierung, Standortberechtigung (auch «Immer»), App-Einstellungen, Weckton (Android über das Plugin `packages/sw_sys`, auch im Dienst) |
| `beacon.dart`, `inc/veh.dart` | Fahrzeuge mit BLE-Beacons: Scans und Meldungen, Anzeige auf der Karte und im Fenster «Einsatzkräfte» |

### Kritische Hinweise unter iOS

Damit ein Alarm auch bei «Nicht stören» und Lautlos ertönt, braucht es die Berechtigung «Critical Alerts». Apple vergibt sie nur auf Antrag: https://developer.apple.com/contact/request/notifications-critical-alerts-entitlement/

Die Freigabe liegt vor: `ios/Runner/Runner.entitlements` enthält «Critical Alerts» und, für die Alarmstufe «hoch», «Time Sensitive Notifications». Beide Fähigkeiten sind bei der App-ID eingeschaltet; das Provisioning-Profil muss danach neu erstellt worden sein (eine Änderung der Fähigkeiten macht das alte ungültig). Beim ersten Start fragt iOS separat nach «Kritische Hinweise» (Einstellungen → Mitteilungen → Swiftwater Rescue). Ohne Erlaubnis kommen Alarme als gewöhnliche Meldung mit Ton.

NFC-Tags am Material brauchen bei der App-ID die Fähigkeit «NFC Tag Reading» (Entitlement `com.apple.developer.nfc.readersession.formats` mit `TAG`). Auch danach ist das Provisioning-Profil neu zu erstellen, sonst scheitert der signierte Build.

Push to Talk ist bei der App-ID ebenfalls eingeschaltet, steht aber noch nicht in den Entitlements: Es braucht das PushToTalk-Framework, den Hintergrundmodus `push-to-talk` und APNs direkt vom Server (`apns-push-type: pushtotalk`, Topic `ch.swiftwaterrescue.app.voip-ptt`, nicht über FCM).

## Bauen

Voraussetzungen:
- Flutter 3.47 (Version wie in `.github/workflows/ci.yml`)
- Android: JDK 17 und das Android SDK
- iOS: macOS mit Xcode 27 oder neuer

```bash
flutter pub get
flutter analyze
flutter test
flutter run                      # auf einem angeschlossenen Gerät
flutter build apk --release      # Android
flutter build ipa --release      # iOS (Signatur in Xcode einrichten)
```

Lokale Builds ohne `--dart-define=APP_VERSION=…` zeigen «Entwicklungsstand ohne Version».

**Tests:** `test/neu_api_test.dart` (Datenschicht), `test/anfahrt_test.dart` und `test/anfahrt_ansicht_test.dart` (Ansicht «Anfahrt»), `test/fahrzeugdisplay_test.dart` und `test/sprachbefehl_test.dart` (CarPlay und Android Auto), `test/bruecke_vertrag_test.dart` (jeder Pfad der Brücke steht in
`api/swiftwater.json`), `test/bruecke_integration_test.dart` (gegen einen laufenden Server; ohne `SWIFTWATER_URL`
übersprungen):

```bash
SWIFTWATER_URL=http://localhost:5080/ SWIFTWATER_BENUTZER=… SWIFTWATER_PASSWORT=… SWIFTWATER_MANDANT=dev flutter test test/bruecke_integration_test.dart
```

### Pipeline (GitHub Actions)

- **CI** (`.github/workflows/ci.yml`): bei jedem Push auf `main` und jedem PR `flutter analyze` und `flutter test`.
  In PRs gleichzeitig Android (APK, Debug-Schlüssel) als Artefakt; iOS (IPA ohne Codesignatur und Startprobe im Simulator)
  nur bei Änderungen an `ios/`, `packages/`, `pubspec.*` oder `ci.yml`, sonst sind diese Jobs übersprungen. Auf `main` läuft
  die Startprobe immer: Startfehler durch reinen Dart-Code zeigen sich erst dort, aber vor TestFlight.
  Ändert ein PR nur `api/swiftwater.json`, `assets/demo/` oder `VERSION` («Abgleich mit dem Server»), laufen bloss Analyse
  und Tests, ohne Builds und Startprobe.
  Ein Push auf `main` geht nach den Tests (iOS auch nach der Startprobe) signiert in die Testkanäle: Google Play «interner
  Test» und TestFlight. Die unsignierten Builds entfallen dort; Android läuft nur, um nach geänderten Abhängigkeiten den
  Gradle-Cache (`.github/actions/gradle-cache`) neu zu füllen.
- Bricht ein iOS-Job nach rund 15 Minuten ohne einen Schritt ab («not acquired by Runner»), hatte GitHub keinen freien Mac:
  «Re-run failed jobs».
- **Release** (`.github/workflows/release.yml`): Server, Web und App haben eine gemeinsame Versionsnummer. Nach dem Release
  der Plattform startet das Server-Repo diesen Workflow mit der Version (`repository_dispatch`, Typ `release`); von Hand
  über «Run workflow». Er baut mit dieser Version und **veröffentlicht sie in den Stores**: Google Play «Produktion» für alle,
  im App Store zur Prüfung eingereicht und nach der Freigabe durch Apple automatisch verteilt. Dazu setzt er den Tag
  `v<Version>` und legt das GitHub-Release mit der signierten APK an. Pakete mit Debug-Schlüssel oder ohne Signatur werden
  nicht veröffentlicht (Herkunft nicht prüfbar).
- **Version und Build-Nummer** (`tool/version.py`): Test-Builds tragen die Version aus `VERSION`; ist sie schon veröffentlicht,
  die nächste Patch-Version (App Store Connect nimmt zu veröffentlichten Versionen keine Builds mehr an). Build-Nummer =
  `BUILD_BASE` (Standard 611213000) plus zweimal die Anzahl Commits und Releases, beim Release plus 1; Android und iOS erhalten
  dieselbe. Beide Stores lehnen kleinere und doppelte Nummern ab: `BUILD_BASE` nie verkleinern.
- **«Neue Funktionen» im App Store**: `ios/fastlane/neue_funktionen.txt`, vor einem Release bei Bedarf anpassen.
- Scheitert ein Store, im Lauf «Re-run failed jobs» wählen, nicht den Release neu starten.

### Stores einrichten

Variablen des Repositorys (nicht des Environments):

| Variable | Bedeutung |
|---|---|
| `ANDROID_SIGNIEREN`, `IOS_SIGNIEREN` | `true` schaltet den Upload je Store ein, für Test und Release |
| `PLAY_TRACK`, `PLAY_TRACK_RELEASE` | Kanäle in Google Play, Standard `internal` und `production` |
| `IOS_AUTO_RELEASE` | `false` = nach der Freigabe durch Apple von Hand veröffentlichen |
| `ASC_LOCALE` | Sprachen für «Neue Funktionen», mit Komma; leer = die der veröffentlichten Version |
| `IOS_RUNNER`, `IOS_XCODE_MAJOR` | Runner und Xcode des signierten iOS-Builds, Standard `xcode-27` und `27` |
| `IOS_RUNNER_PRUEFUNG` | Runner der iOS-Prüfungen in der CI (ohne Signierung), Standard `macos-latest`; bei langen Wartezeiten `macos-26-intel` (startet sofort, baut rund dreimal so lange) |

Geheimnisse, **nur im Environment `store`** (nur `main`), nie im Repository und nie in Jobs für Pull Requests:

| Geheimnis | Inhalt |
|---|---|
| `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` | Upload-Schlüssel (Keystore als Base64) |
| `PLAY_SERVICE_ACCOUNT_JSON` | Dienstkonto mit Zugriff in der Play Console |
| `IOS_CERT_P12_BASE64`, `IOS_CERT_PASSWORD`, `IOS_TEAM_ID` | Distribution-Zertifikat (Base64) und Team |
| `IOS_PROFILE_BASE64` | Profil «App Store Connect» für `ch.swiftwaterrescue.app` (Base64) |
| `IOS_PROFILE_EINSATZ_BASE64` | Profil «App Store Connect» für `ch.swiftwaterrescue.app.Einsatz` (Base64) |
| `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` | API-Schlüssel von App Store Connect |
| `FCM_API_KEY`, `FCM_PROJECT_ID`, `FCM_SENDER_ID`, `FCM_APP_ID_ANDROID`, `FCM_APP_ID_IOS` | Push, siehe unten |

Fehlt eines, bricht der Upload ab und nennt es. Das Profil der App muss jede Berechtigung aus `Runner.entitlements` enthalten;
das prüft `tool/ios_signieren.py` vor dem Build.

### CarPlay und Live-Aktivität (iOS)

- Die App braucht die Freigabe von Apple für CarPlay, Kategorie «Public Safety» (`com.apple.developer.carplay-public-safety`
  in `Runner.entitlements`). Das Profil der App muss sie enthalten, sonst scheitert der signierte Build.
- Die Live-Aktivität zeichnet die Erweiterung `ios/Einsatz` (`ch.swiftwaterrescue.app.Einsatz`, ab iOS 16.2). Sie braucht eine eigene
  App-ID und ein eigenes Profil.
- Handyfenster und CarPlay teilen sich eine Flutter-Engine (`AppDelegate.engine`). Die CI startet die App dazu im Simulator
  (`ios/RunnerTests`).
- Android Auto von Hand prüfen: Desktop Head Unit aus dem Android SDK, in Android Auto unter den Entwicklereinstellungen
  «Unbekannte Quellen» zulassen.

### Push einrichten (optional)

1. In der [Firebase-Konsole](https://console.firebase.google.com/) ein Projekt anlegen und darin eine Android-App und eine
   iOS-App mit der Paket-ID `ch.swiftwaterrescue.app` hinzufügen.
2. iOS: In Firebase unter Cloud Messaging den APNs-Schlüssel (`.p8`) des Apple-Developer-Kontos hinterlegen. In der App-ID
   «Push Notifications» einschalten.
3. API-Schlüssel, Projekt-ID, Sender-ID und App-ID je Plattform beim Bauen mit `--dart-define=FCM_API_KEY=…`,
   `FCM_PROJECT_ID`, `FCM_SENDER_ID`, `FCM_APP_ID_ANDROID`, `FCM_APP_ID_IOS` übergeben. Es braucht weder
   `google-services.json` noch `GoogleService-Info.plist`.
4. Der Server braucht das Dienstkonto desselben Firebase-Projekts (siehe Betriebsdokumentation des Servers).

Die Startseite der App nennt je Konto, woran Push scheitert (nicht eingebaut, Mitteilungen ausgeschaltet, kein
APNs-Token, kein Firebase-Token, Anmeldung beim Server). Ein Server ohne Firebase meldet das; die App überwacht dann nur
per Abfrage und fragt höchstens alle 6 Stunden erneut nach.

## Sicherheit auf dem Gerät

- **Abmelden und Konto entfernen** löschen die Tokens des Kontos aus dem sicheren Speicher, die gemerkten Stände
  (`boot_<id>`, `last_<id>`), die vorgemerkten Aktionen und Standorte (`ausgang_<id>`, `pospuffer_<id>`), die
  Offline-Dokumente, die Vorschaubilder des Gefahrenkatasters und die wartenden Fotos (`aufraeumen.dart`) sowie den Speicher der
  Webansicht (`webSpeicherLeeren`). Meldet der Server ab, bleiben nur die noch nicht gesendeten Fotos.
- **Verschlüsselung** (`tresor.dart`): Die gemerkten Stände, vorgemerkten Aktionen und Standorte liegen nur mit
  AES-256-GCM verschlüsselt in den Einstellungen, Offline-Dokumente, Vorschaubilder des Katasters und wartende Fotos ebenso im Datenordner. Der
  Schlüssel liegt im sicheren Speicher und verlässt das Gerät nicht (iOS: «nur dieses Gerät»); ohne ihn (neues Gerät,
  Sicherung) gelten die Stände als nicht vorhanden. Stände älterer Versionen bleiben lesbar und werden beim nächsten
  Schreiben verschlüsselt. Ist der sichere Speicher gestört, legt die App keine Kopien des Servers ab; vorgemerkte
  Aktionen (Notruf) und eigene Fotos behält sie dann unverschlüsselt, damit sie nicht verloren gehen.
- **Sicherung**: Android sichert nichts in die Cloud und überträgt nichts auf ein anderes Gerät (`allowBackup`,
  `data_extraction_rules.xml`). iOS nimmt den Datenordner von der iCloud- und Computer-Sicherung aus (`AppDelegate.swift`);
  Konten und Schlüssel im Schlüsselbund gelten nur für dieses Gerät.
- **Sperrbildschirm** (Android): Die App erscheint für den Vollbild-Alarm über dem Sperrbildschirm. Solange das Gerät
  gesperrt ist, zeigt sie nur den Alarm; alles andere verdeckt `Sperrschutz` (`sperre.dart`) bis zum Entsperren.
  Welche Meldungen auf dem Sperrbildschirm ihren Inhalt zeigen, stellt die Organisation ein (Verwaltung «Erreichbarkeit»,
  `me.lock_screen` aus `meine/erreichbarkeit`): nur Alarme (Standard), alle oder keine; ohne Inhalt entscheidet die
  Einstellung des Geräts. Die App merkt sich den Wert je Konto (`sperreMerken`), wenn sie `me` lädt. Unter iOS gilt
  immer die Einstellung des Geräts («Vorschau zeigen»).
- **Server-Adresse**: `http` nur für lokale Adressen der Entwicklung; das Anmeldeformular zeigt, an welchen Host die
  Anmeldung geht.
- **Push** des neuen Servers: Zuordnung über Organisation und Konto (`kontoZuPush`), nicht über die Organisation allein.

## Regeln

- Landesgrenzen (`assets/laender.json`, vereinfacht) für die Regeln am Steuer: Natural Earth, gemeinfrei.
- Keine festen Server-Adressen und keine internen Angaben im Code: Konfiguration kommt über `--dart-define` oder die
  Anmeldung.
- Schlüssel, Zertifikate, Profile, `key.properties` und Firebase-Dateien nie einchecken (`.gitignore`).
- Neue Bibliotheken der App auch auf der Seite «Impressum, Lizenzen & Datenschutz» der Web-App nachführen lassen.
- Sicherheitslücken bitte nicht als öffentliches Issue melden, sondern wie in [SECURITY.md](SECURITY.md) beschrieben.
