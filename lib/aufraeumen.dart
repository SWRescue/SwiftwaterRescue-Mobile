// Daten eines Kontos auf dem Gerät entfernen: Beim Abmelden und beim Entfernen eines Kontos bleiben sonst Profil, Rollen,
// der letzte Einsatzstand mit Nachrichten, die Offline-Dokumente und wartende Fotos auf dem Gerät lesbar.
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'accounts.dart';
import 'ausgang.dart';
import 'fahrten.dart';
import 'fahrtwache.dart';
import 'note_aktion.dart';
import 'inc/gefahrenkataster_fotos.dart' show katasterBilderVergessen;
import 'inc/rundgang_ablage.dart';
import 'inc/funkplan_regeln.dart' show funkStandSchluessel;
import 'inc/schichten.dart' show schichtenSchluessel;
import 'rueckzug_merker.dart';
import 'standort_puffer.dart';
import 'auto/live.dart';
import 'auto/unterhaltung.dart';

/// Schlüssel der gemerkten Stände eines Kontos (inc/store.dart: Anmeldung und letzter Einsatzstand für den Betrieb ohne Netz)
List<String> kontoSchluessel(String id) => ['boot_$id', 'last_$id', 'anf_$id'];

/// Vorschaubilder des Gefahrenkatasters (inc/gefahrenkataster_fotos.dart)
String katasterOrdner(String wurzel, String id) => '$wurzel/kataster/$id';

/// Ordner eines Kontos unter dem Datenordner der App: Offline-Dokumente (inc/docs.dart), Vorschaubilder und wartende Fotos (inc/photos.dart)
List<String> kontoOrdner(String wurzel, String id, {bool fotos = true}) => ['$wurzel/docs/$id', katasterOrdner(wurzel, id), rundgangBilderOrdner(wurzel, id), if (fotos) ...['$wurzel/phq_$id', fahrtenFotoOrdner(wurzel, id), rundgangFotoOrdner(wurzel, id)]];

/// Gemerkte Stände und Dateien eines Kontos löschen. fotos: false behält die Fotos, die noch nicht gesendet sind
/// (der Server hat abgemeldet, nach der neuen Anmeldung gehen sie hinaus).
Future<void> kontoDatenLoeschen(String id, {bool fotos = true, String? wurzel}) async {
  try {
    final sp = await SharedPreferences.getInstance();
    for (final k in kontoSchluessel(id)) {
      await sp.remove(k);
    }
  } catch (_) {}
  // Funkloch: vorgemerkte Aktionen und gemerkte Standorte gehören nicht mehr aufs Gerät
  try {
    final p = AusgangPrefs();
    await p.schreiben(ausgangSchluessel(id), null);
    await p.schreiben(ausgangSchluessel(noteAusgangKonto(id)), null);
    await p.schreiben(NoteVorgabe.schluessel(id), null);
    await p.schreiben(RzMerker.schluessel(id), null);
    await Unterhaltung.loeschen(id);
    await AutoAuftraege.vergessen(id);
    await LiveAnzeige.ende(id);
    await p.schreiben(pufferSchluessel(id), null);
    await p.schreiben(funkStandSchluessel(id), null);
    // Fahrten: der Zwischenstand geht immer, noch nicht gesendete Fahrten und Schäden wie die Fotos nur beim eigenen Abmelden
    await p.schreiben(fahrtenStandSchluessel(id), null);
    if (fotos) await p.schreiben(fahrtenSchluessel(id), null);
    await p.schreiben(schichtenSchluessel(id), null);
    // Rundgänge: ebenso, nicht gesendete Ergebnisse gehen nur beim eigenen Abmelden
    await p.schreiben(rundgangStandSchluessel(id), null);
    if (fotos) await p.schreiben(ausgangSchluessel(rundgangAusgangKonto(id)), null);
    Rundgangspeicher.vergessen(id);
    Fahrtenpuffer.vergessen(id);
    katasterBilderVergessen(id);
    await Fahrtwache.vergessen(id);
  } catch (_) {}
  try {
    final w = wurzel ?? (await getApplicationSupportDirectory()).path;
    for (final o in kontoOrdner(w, id, fotos: fotos)) {
      final d = Directory(o);
      if (await d.exists()) await d.delete(recursive: true);
    }
  } catch (_) {}
}

/// Konto abmelden: Die Tokens verlassen den sicheren Speicher, die Daten das Gerät.
Future<void> kontoAbmelden(String id, {bool fotos = true}) async {
  await Accounts.update(id, (x) {
    x.loggedOut = true;
    x.token = '';
  });
  await kontoDatenLoeschen(id, fotos: fotos);
}
