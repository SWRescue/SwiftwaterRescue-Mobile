# Swiftwater Rescue – native App – Projektkontext für Claude Code

Sprache: Code-Kommentare, Commits, Dokumentation und Kommunikation auf Deutsch (Schweizer Rechtschreibung, «ss» statt «ß»).
Fachbegriffe im Code deutsch, technische Begriffe englisch.

## Zweck
Native App (Flutter) für Android und iOS der Plattform Swiftwater Rescue. Dieses Repository ist **öffentlich**. Server
(ASP.NET Core) und Web-App (Angular) liegen in einem privaten Repository; die Entscheide (ADRs) und die
Bedienungsanleitung stehen dort. Aufbau und Abläufe: `README.md`.

## Öffentliches Repository
- Nie einchecken: Schlüssel, Keystores, Zertifikate, Profile, `key.properties`, `google-services.json`,
  `GoogleService-Info.plist`, Zugangsdaten, feste Server-Adressen, Namen oder Daten von Organisationen und Personen.
  Konfiguration kommt über `--dart-define` oder die Anmeldung.
- Keine Verweise auf interne Dokumente oder Systeme in Code, Commits und PRs.
- Workflows: kein `pull_request_target`; Geheimnisse nur im Environment `store`, nie in Jobs, die für PRs laufen.

## Server-Anbindung
- `lib/neu/` spricht die neue API, `lib/neu/bruecke.dart` übersetzt alte Routen auf neue Endpunkte.
- `api/swiftwater.json` (API-Vertrag), `assets/demo/` (Demo-Szenarien) und `VERSION` kommen über den automatischen PR
  «Abgleich mit dem Server». **Nie von Hand ändern.** Fehlt der App ein Endpunkt, muss er zuerst im Server-Repo entstehen
  (und dort in `tools/vertrag/app-pfade.txt` stehen).
- `test/bruecke_vertrag_test.dart` prüft, dass jeder Pfad der Brücke im Vertrag steht.

## Arbeitsweise
- Kleine PRs je Anwendungsfall, jeder mit Tests.
- Vor jedem Commit: `flutter analyze` und `flutter test`.
- Neue sichtbare Texte in `assets/i18n/{en,fr,it}.json` (Schlüssel = deutscher Text); dafür den Agenten `uebersetzung`
  einsetzen (`.claude/agents/`), immer, sobald sichtbare Texte neu sind oder sich ändern.

## Grosse Dateien
Nie ganz lesen, zuerst mit Grep suchen und dann nur den Bereich mit `offset`/`limit`: `api/swiftwater.json`,
`lib/neu/bruecke.dart`, `lib/inc/*.dart` (Teile mit `part`), `assets/i18n/*.json`.
