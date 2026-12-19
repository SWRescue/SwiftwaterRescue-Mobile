// Verschlüsselte Ablage auf dem Gerät: Zwischenstände (gemerkte Anmeldung, letzter Einsatzstand mit Nachrichten, vorgemerkte
// Aktionen, gemerkte Standorte), Offline-Dokumente und wartende Fotos liegen nur verschlüsselt in SharedPreferences bzw. im Datenordner.
// AES-256-GCM, ein Schlüssel je Gerät im sicheren Speicher (Android Keystore, iOS-Schlüsselbund «nur dieses Gerät»): Eine Sicherung
// oder Kopie der Dateien ist ohne das Gerät nicht lesbar. Fehlt der Schlüssel (neues Gerät, App neu installiert), gelten die alten
// Stände als nicht vorhanden. Stände aus Versionen ohne Verschlüsselung liest die App weiter, beim nächsten Schreiben werden sie verschlüsselt.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:pointycastle/export.dart';

/// Ablage des Schlüssels (austauschbar für Tests)
abstract class SchluesselAblage {
  Future<String?> lesen();
  Future<void> schreiben(String wert);
}

class _SichereAblage implements SchluesselAblage {
  // «nur dieses Gerät»: geht nicht in Sicherungen auf ein anderes Gerät; nach dem ersten Entsperren lesbar (Standortdienst, Push im Hintergrund)
  static const _s = FlutterSecureStorage(iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device));
  static const _k = 'tresor_schluessel';
  @override
  Future<String?> lesen() => _s.read(key: _k);
  @override
  Future<void> schreiben(String wert) => _s.write(key: _k, value: wert);
}

/// Schlüssel nicht verfügbar (sicherer Speicher gestört): nichts unverschlüsselt ablegen
class TresorFehler implements Exception {
  const TresorFehler(this.grund);
  final String grund;
  @override
  String toString() => 'TresorFehler: $grund';
}

class Tresor {
  Tresor._();

  /// Kennung verschlüsselter Texte und Dateien (Version 1: AES-256-GCM, 12 Byte Nonce, 16 Byte Tag)
  static const textKennung = 'sw1:';
  static final dateiKennung = Uint8List.fromList(utf8.encode('SWT1'));
  static const _nonce = 12;

  static SchluesselAblage ablage = _SichereAblage();
  static Future<Uint8List>? _schluessel;
  static final _zufall = Random.secure();

  /// Für Tests: andere Ablage, Schlüssel neu laden
  static void zuruecksetzen([SchluesselAblage? neu]) {
    if (neu != null) ablage = neu;
    _schluessel = null;
  }

  static Future<Uint8List> _laden() async {
    final vorhanden = await ablage.lesen(); // Ausnahme: Speicher gestört, keinen neuen Schlüssel erzeugen (die alten Stände wären verloren)
    if (vorhanden != null) return base64Decode(vorhanden);
    final neu = base64Encode(_zufallBytes(32));
    await ablage.schreiben(neu);
    // Oberfläche und Standortdienst (eigenes Isolate) können gleichzeitig einen Schlüssel anlegen: es gilt, was im Speicher steht
    return base64Decode(await ablage.lesen() ?? neu);
  }

  static Future<Uint8List> _key() {
    final f = _schluessel ??= _laden();
    return f.catchError((Object e) {
      _schluessel = null; // beim nächsten Mal erneut versuchen
      throw TresorFehler('$e');
    });
  }

  static Uint8List _zufallBytes(int n) => Uint8List.fromList(List<int>.generate(n, (_) => _zufall.nextInt(256)));

  static Uint8List _gcm(bool verschl, Uint8List key, Uint8List nonce, Uint8List daten) =>
      (GCMBlockCipher(AESEngine())..init(verschl, AEADParameters(KeyParameter(key), 128, nonce, Uint8List(0)))).process(daten);

  /// Grosse Dateien (Dokumente, Fotos) in einem eigenen Isolate, damit die Oberfläche nicht stockt
  static const _gross = 256 * 1024;
  static Future<Uint8List> _lauf(bool verschl, Uint8List key, Uint8List nonce, Uint8List daten) =>
      daten.length < _gross ? Future.value(_gcm(verschl, key, nonce, daten)) : Isolate.run(() => _gcm(verschl, key, nonce, daten));

  static Future<Uint8List> _verschl(List<int> klar) async {
    final key = await _key(), nonce = _zufallBytes(_nonce);
    return Uint8List.fromList([...nonce, ...await _lauf(true, key, nonce, Uint8List.fromList(klar))]);
  }

  static Future<Uint8List?> _entschl(Uint8List roh) async {
    if (roh.length < _nonce + 16) return null;
    final key = await _key();
    try {
      return await _lauf(false, key, roh.sublist(0, _nonce), roh.sublist(_nonce));
    } catch (_) {
      return null; // anderer Schlüssel oder verändert: wie nicht vorhanden
    }
  }

  /// Text verschlüsseln (für SharedPreferences). Wirft TresorFehler, wenn kein Schlüssel verfügbar ist.
  static Future<String> text(String klar) async => '$textKennung${base64Encode(await _verschl(utf8.encode(klar)))}';

  /// Gespeicherten Text lesen: verschlüsselt → Klartext; ohne Kennung (ältere Version) unverändert; nicht lesbar → null
  static Future<String?> textLesen(String? gespeichert) async {
    if (gespeichert == null) return null;
    if (!gespeichert.startsWith(textKennung)) return gespeichert;
    try {
      final b = await _entschl(base64Decode(gespeichert.substring(textKennung.length)));
      return b == null ? null : utf8.decode(b);
    } catch (_) {
      return null;
    }
  }

  static bool istVerschluesselt(List<int> b) => b.length >= dateiKennung.length && _gleich(b, dateiKennung);

  static bool _gleich(List<int> b, Uint8List k) {
    for (var i = 0; i < k.length; i++) {
      if (b[i] != k[i]) return false;
    }
    return true;
  }

  /// Dateiinhalt verschlüsseln. Wirft TresorFehler, wenn kein Schlüssel verfügbar ist.
  static Future<Uint8List> bytes(List<int> klar) async => Uint8List.fromList([...dateiKennung, ...await _verschl(klar)]);

  /// Dateiinhalt lesen: verschlüsselt → Klartext; ohne Kennung (ältere Version) unverändert; nicht lesbar → null
  static Future<Uint8List?> bytesLesen(List<int> roh) async {
    if (!istVerschluesselt(roh)) return Uint8List.fromList(roh);
    try {
      return await _entschl(Uint8List.fromList(roh.sublist(dateiKennung.length)));
    } catch (_) {
      return null;
    }
  }
}

/// Dateien im Datenordner der App verschlüsselt schreiben und lesen
extension TresorDatei on File {
  /// verschlüsselt schreiben; klartextErlaubt: ohne Schlüssel unverschlüsselt (eigene, noch nicht gesendete Eingaben), sonst TresorFehler
  Future<void> tresorSchreiben(List<int> klar, {bool klartextErlaubt = false}) async {
    List<int> w;
    try {
      w = await Tresor.bytes(klar);
    } on TresorFehler {
      if (!klartextErlaubt) rethrow;
      w = klar;
    }
    await writeAsBytes(w, flush: true);
  }

  Future<void> tresorSchreibenText(String klar, {bool klartextErlaubt = false}) => tresorSchreiben(utf8.encode(klar), klartextErlaubt: klartextErlaubt);

  /// lesen (auch unverschlüsselte Dateien älterer Versionen); nicht lesbar → null
  Future<Uint8List?> tresorLesen() async => Tresor.bytesLesen(await readAsBytes());

  Future<String?> tresorLesenText() async {
    final b = await tresorLesen();
    return b == null ? null : utf8.decode(b);
  }

  /// Datei einer älteren Version nachträglich verschlüsseln (ohne Schlüssel bleibt sie, wie sie ist)
  Future<void> tresorNachfuehren() async {
    try {
      final roh = await readAsBytes();
      if (!Tresor.istVerschluesselt(roh)) await writeAsBytes(await Tresor.bytes(roh), flush: true);
    } catch (_) {}
  }
}
