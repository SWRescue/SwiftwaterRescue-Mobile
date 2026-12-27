// NFC-Tags am Material: lesen, beschreiben, sperren. Auf dem Tag stehen zwei Einträge:
// 1. ein leerer Eintrag des eigenen Typs `ch.swiftwaterrescue:material`, daran erkennt Android die App ohne Domain im Paket,
// 2. dieselbe Adresse wie im QR-Code (materiallink.dart), die das iPhone im Browser öffnet.
// Namen, Inventar-Nr. und Personen stehen nie auf dem Tag. Das Gerät steckt hinter [Nfc], damit Tests ohne NFC auskommen.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:nfc_manager/ndef_record.dart';
import 'package:nfc_manager/nfc_manager.dart';
import 'package:nfc_manager/nfc_manager_android.dart';
import 'package:nfc_manager_ndef/nfc_manager_ndef.dart';

import 'materiallink.dart';

const tagTyp = 'ch.swiftwaterrescue:material';

/// Inhalt des Tags zu einer Adresse
NdefMessage tagNachricht(String adresse) {
  final (code, rest) = adresse.startsWith('https://') ? (4, adresse.substring(8)) : (adresse.startsWith('http://') ? (3, adresse.substring(7)) : (0, adresse));
  return NdefMessage(records: [
    NdefRecord(typeNameFormat: TypeNameFormat.external, type: ascii.encode(tagTyp), identifier: Uint8List(0), payload: Uint8List(0)),
    NdefRecord(typeNameFormat: TypeNameFormat.wellKnown, type: ascii.encode('U'), identifier: Uint8List(0), payload: Uint8List.fromList([code, ...utf8.encode(rest)])),
  ]);
}

/// Adresse des ersten URI-Eintrags (nur http und https); null, wenn keiner da ist
String? tagAdresse(NdefMessage? m) {
  for (final r in m?.records ?? const <NdefRecord>[]) {
    if (r.typeNameFormat != TypeNameFormat.wellKnown || r.type.length != 1 || r.type[0] != 0x55 || r.payload.isEmpty) continue;
    final vorne = const {0: '', 1: 'http://www.', 2: 'https://www.', 3: 'http://', 4: 'https://'}[r.payload[0]];
    if (vorne == null) continue;
    final a = '$vorne${utf8.decode(r.payload.sublist(1), allowMalformed: true)}';
    if (a.startsWith('http')) return a;
  }
  return null;
}

/// Steht nichts auf dem Tag?
bool tagLeer(NdefMessage? m) => m == null || m.records.every((r) => r.typeNameFormat == TypeNameFormat.empty);

String _bytes(NdefMessage? m) => tagLeer(m) ? '' : base64.encode(m!.encode());

/// Ein Tag am Handy
abstract class NfcGriff {
  /// Inhalt beim Erkennen; null = leer oder nicht lesbar
  NdefMessage? get inhalt;

  /// Kann der Tag unsere Einträge tragen? Android formatiert fabrikneue Tags beim ersten Schreiben ([formatierbar]).
  bool get ndef;
  bool get formatierbar;
  bool get beschreibbar;

  /// Platz in Byte; null = unbekannt
  int? get platz;

  /// Lässt sich der Tag sperren? null = unbekannt (iOS)
  bool? get sperrbar;
  Future<void> schreiben(NdefMessage m);
  Future<NdefMessage?> lesen();
  Future<void> sperren();
}

enum NfcStand { an, aus, fehlt }

abstract class Nfc {
  static Nfc i = NfcGeraet();

  Future<NfcStand> stand();

  /// iOS liest in einem eigenen Fenster, das nach etwa einer Minute endet; Android liest, solange die Seite offen ist.
  bool get fenster;
  Future<void> starten(String hinweis, Future<void> Function(NfcGriff t) erkannt, void Function() beendet);
  Future<void> stoppen();
}

class NfcGeraet implements Nfc {
  @override
  bool get fenster => Platform.isIOS;

  @override
  Future<NfcStand> stand() async {
    if (!Platform.isAndroid && !Platform.isIOS) return NfcStand.fehlt;
    try {
      return switch (await NfcManager.instance.checkAvailability()) {
        NfcAvailability.enabled => NfcStand.an,
        NfcAvailability.disabled => NfcStand.aus,
        NfcAvailability.unsupported => NfcStand.fehlt,
      };
    } catch (_) {
      return NfcStand.fehlt;
    }
  }

  @override
  Future<void> starten(String hinweis, Future<void> Function(NfcGriff t) erkannt, void Function() beendet) => NfcManager.instance.startSession(
        pollingOptions: {NfcPollingOption.iso14443},
        alertMessageIos: hinweis,
        invalidateAfterFirstReadIos: false, // nach jedem Tag weiter lesen
        onSessionErrorIos: (_) => beendet(),
        onDiscovered: (tag) async => erkannt(_GeraetTag(tag)),
      );

  @override
  Future<void> stoppen() => NfcManager.instance.stopSession();
}

class _GeraetTag implements NfcGriff {
  _GeraetTag(NfcTag t)
      : _n = Ndef.from(t),
        _f = Platform.isAndroid ? NdefFormatableAndroid.from(t) : null;
  final Ndef? _n;
  final NdefFormatableAndroid? _f;

  @override
  NdefMessage? get inhalt => _n?.cachedMessage;
  @override
  bool get ndef => _n != null;
  @override
  bool get formatierbar => _n == null && _f != null;
  @override
  bool get beschreibbar => _n?.isWritable ?? _f != null;
  @override
  int? get platz => _n?.maxSize;
  @override
  bool? get sperrbar => _n?.additionalData['canMakeReadOnly'] as bool?;
  @override
  Future<void> schreiben(NdefMessage m) => _n != null ? _n.write(message: m) : _f!.format(m);
  @override
  Future<NdefMessage?> lesen() async => _n?.read();
  @override
  Future<void> sperren() async => _n?.writeLock();
}

/// Wer gerade Tags erhält
class NfcHoerer {
  NfcHoerer(this.hinweis, this.erkannt, {this.beendet});

  /// Text im Fenster von iOS
  final String hinweis;
  final Future<void> Function(NfcGriff t) erkannt;

  /// Das Lesen endete, ohne dass die Seite es wollte (iOS: abgebrochen oder Zeit abgelaufen)
  final void Function()? beendet;
}

/// Verteilt Tags an die oberste Seite, die sie braucht. Schliesst sie, liest unter Android die Seite darunter weiter; braucht niemand
/// mehr Tags, ist das Lesen aus.
class NfcRunde {
  NfcRunde._();
  static final _stapel = <NfcHoerer>[];
  static Future<void> _kette = Future.value();
  static int _lauf = 0;
  static bool _an = false;

  /// So lange liest Android nach dem Schliessen der letzten Seite weiter. Liegt der Tag noch am Handy, gäbe ihn das System sonst sofort als
  /// neu gefunden weiter und die App öffnete dasselbe Material nochmals.
  @visibleForTesting
  static Duration nachlauf = const Duration(seconds: 2);
  static String? _gesehen;
  static DateTime _zeit = DateTime(2000);

  /// Jeder Test hat seine eigene Zeit; die Kette des vorherigen liefe dort nie weiter
  @visibleForTesting
  static void neuBeginnen() {
    _stapel.clear();
    _kette = Future.value();
    _lauf++;
    _an = false;
    _gesehen = null;
  }

  /// Adresse, die eben auf einem Tag stand, gelesen oder geschrieben
  static void gesehen(String? adresse) {
    _gesehen = adresse;
    _zeit = DateTime.now();
  }

  /// Hat eine Seite der App diesen Tag eben selbst gelesen?
  static bool eben(String adresse) => adresse == _gesehen && DateTime.now().difference(_zeit).inSeconds < 10;

  @visibleForTesting
  static bool get laeuft => _an;

  static Future<void> _danach(Future<void> Function() f) => _kette = _kette.then((_) => f()).catchError((Object _) {});

  static Future<void> an(NfcHoerer h) {
    _stapel.remove(h);
    if (Nfc.i.fenster) {
      for (final x in _stapel) {
        x.beendet?.call(); // iOS kennt nur ein Lesefenster
      }
    }
    _stapel.add(h);
    return _danach(() async {
      if (!_stapel.contains(h)) return;
      if (_an && Nfc.i.fenster) await _stopp();
      if (_an) return;
      final lauf = ++_lauf;
      _an = true;
      try {
        await Nfc.i.starten(h.hinweis, (t) async {
          if (lauf != _lauf) return;
          gesehen(tagAdresse(t.inhalt));
          if (_stapel.isNotEmpty) await _stapel.last.erkannt(t);
        }, () {
          if (lauf != _lauf) return; // selbst beendet
          _an = false;
          _lauf++;
          if (_stapel.isNotEmpty) _stapel.last.beendet?.call();
        });
      } catch (_) {
        _an = false;
        h.beendet?.call();
      }
    });
  }

  static Future<void> aus(NfcHoerer h) {
    final oben = _stapel.isNotEmpty && identical(_stapel.last, h);
    _stapel.remove(h);
    Future<void> ende() => _danach(() async {
          if (_an && (_stapel.isEmpty || oben && Nfc.i.fenster)) await _stopp();
        });
    if (Nfc.i.fenster || nachlauf == Duration.zero) return ende();
    if (_stapel.isEmpty) Timer(nachlauf, ende);
    return Future.value();
  }

  static Future<void> _stopp() async {
    _lauf++;
    _an = false;
    if (_gesehen != null) _zeit = DateTime.now();
    await Nfc.i.stoppen();
  }
}

/// Ergebnis eines Antippens beim Beschreiben
enum TagSchritt {
  /// geschrieben und zur Kontrolle gelesen (oder stand schon richtig da)
  beschrieben,

  /// frisch formatiert: zur Kontrolle nochmals antippen
  nochmals,

  /// der Tag führt zu anderem Material der Organisation ([TagAuftrag.anderes]) bzw. trägt fremden Inhalt
  anderesMaterial,
  fremderInhalt,
  schreibgeschuetzt,
  zuKlein,
  ungeeignet,

  /// nach dem Schreiben stand etwas anderes auf dem Tag
  kontrolleFalsch,
  fehler,

  /// Kontrolle der Sperre beim zweiten Antippen
  gesperrt,
  nichtGesperrt,
  andererTag,
}

/// Beschreibt einen Tag Schritt für Schritt: prüfen, bei vorhandenem Inhalt nachfragen, schreiben, zur Kontrolle lesen, auf Wunsch sperren.
/// «Gesperrt» gilt erst, wenn der Tag beim erneuten Lesen nicht mehr beschreibbar ist: Der Aufruf zum Sperren meldet das nicht sicher.
class TagAuftrag {
  TagAuftrag(this.link, {this.sperren = false});
  final MaterialLink link;
  bool sperren;

  /// Der Tag trägt die richtige Adresse und ist kontrolliert
  bool beschrieben = false;

  /// Gesperrt? null = nicht verlangt oder noch nicht kontrolliert
  bool? gesperrt;
  bool sperreOffen = false, nichtSperrbar = false;

  /// Kennung, die vorher auf dem Tag stand (nur Material derselben Organisation)
  String? ersetzt;
  MaterialLink? anderes;
  int? platz;
  String? _erlaubt, _gefragt;

  late final NdefMessage nachricht = tagNachricht(link.adresse);
  int get groesse => nachricht.byteLength;

  /// Die Person will den eben gezeigten Tag überschreiben; für jeden anderen fragt die App wieder.
  void ueberschreiben() => _erlaubt = _gefragt;

  Future<TagSchritt> antippen(NfcGriff t) async {
    final alt = _bytes(t.inhalt), richtig = alt == _bytes(nachricht);
    if (beschrieben) {
      if (!richtig) return TagSchritt.andererTag;
      if (!sperreOffen) return TagSchritt.beschrieben;
      sperreOffen = false;
      gesperrt = !t.beschreibbar;
      return gesperrt! ? TagSchritt.gesperrt : TagSchritt.nichtGesperrt;
    }
    if (!richtig) {
      platz = t.platz;
      if (!t.ndef && !t.formatierbar) return TagSchritt.ungeeignet;
      if (!t.beschreibbar) return TagSchritt.schreibgeschuetzt;
      if (t.platz case final p? when groesse > p) return TagSchritt.zuKlein;
      final da = materialLinkAus(tagAdresse(t.inhalt)), eigene = da != null && da.gehoertZu(link.base, link.organisation);
      final selbes = eigene && da.kennung == link.kennung;
      if (alt.isNotEmpty && !selbes && _erlaubt != alt) {
        _gefragt = alt;
        anderes = eigene ? da : null;
        return eigene ? TagSchritt.anderesMaterial : TagSchritt.fremderInhalt;
      }
      try {
        await t.schreiben(nachricht);
        ersetzt = eigene && !selbes ? da.kennung : null;
        if (!t.ndef) return TagSchritt.nochmals;
        if (_bytes(await t.lesen()) != _bytes(nachricht)) return TagSchritt.kontrolleFalsch;
      } catch (_) {
        return TagSchritt.fehler;
      }
    }
    beschrieben = true;
    if (sperren) {
      if (!t.beschreibbar) {
        gesperrt = true;
      } else if (t.sperrbar == false) {
        gesperrt = false;
        nichtSperrbar = true;
      } else {
        try {
          await t.sperren();
        } catch (_) {/* zeigt sich bei der Kontrolle */}
        sperreOffen = true;
      }
    }
    return TagSchritt.beschrieben;
  }
}
