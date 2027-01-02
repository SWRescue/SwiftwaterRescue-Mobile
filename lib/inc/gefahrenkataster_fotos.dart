// Fotos des Gefahrenkatasters (SWRescue/SwiftwaterRescue#402): Vorschaubilder der freigegebenen Stellen liegen verschlüsselt auf dem
// Gerät, damit sie auch ohne Verbindung da sind; grosse Bilder nur mit Verbindung. Neue Fotos bereitet das Gerät vor dem Senden auf:
// aufrecht, höchstens 1600 px, ohne Metadaten, mit kleinem Vorschaubild.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import '../aufraeumen.dart' show katasterOrdner;
import '../tresor.dart';
import 'docs.dart' show jedenFuerSich;
import 'store.dart';
import 'util.dart';

/// Längste Kante und Qualität wie in der Web-App
const _kante = 1600, _qualitaet = 75, _vorschauKante = 320, _vorschauQualitaet = 60;

/// So viele Vorschaubilder hält das Gerät höchstens bereit
const katasterBilderHoechstens = 500;

typedef Katasterfoto = ({Uint8List bild, Uint8List vorschau, DateTime? aufnahme});

/// Foto zum Senden vorbereiten; null, wenn es kein lesbares JPEG ist. Rechnet lange, darum in einem eigenen Isolate aufrufen.
Katasterfoto? katasterfotoAufbereiten(Uint8List roh) {
  try {
    final b = img.decodeJpg(roh);
    if (b == null) return null;
    // «JJJJ:MM:TT hh:mm:ss» in Ortszeit
    final m = RegExp(r'^(\d{4}):(\d{2}):(\d{2}) (\d{2}):(\d{2}):(\d{2})').firstMatch('${b.exif.exifIfd[0x9003] ?? ''}');
    final zeit = m == null ? null : DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!), int.parse(m[4]!), int.parse(m[5]!), int.parse(m[6]!));
    final gerade = img.bakeOrientation(b)..exif = img.ExifData();
    Uint8List jpeg(int kante, int qualitaet) {
      final quer = gerade.width >= gerade.height, lang = quer ? gerade.width : gerade.height;
      final x = lang <= kante ? gerade : img.copyResize(gerade, width: quer ? kante : null, height: quer ? null : kante, interpolation: img.Interpolation.average);
      return img.encodeJpg(x..exif = img.ExifData(), quality: qualitaet);
    }

    return (bild: jpeg(_kante, _qualitaet), vorschau: jpeg(_vorschauKante, _vorschauQualitaet), aufnahme: zeit);
  } catch (_) {
    return null;
  }
}

final _kennung = RegExp(r'^[0-9a-fA-F-]{36}$');

Future<File?> _datei(IncStore s, String foto) async {
  if (!_kennung.hasMatch(foto)) return null;
  final d = Directory(katasterOrdner((await getApplicationSupportDirectory()).path, s.acc.id));
  if (!await d.exists()) await d.create(recursive: true);
  return File('${d.path}/$foto.bin');
}

/// Bild einer freigegebenen Stelle; klein zuerst vom Gerät
Future<Uint8List> katasterBild(IncStore s, String stelle, String foto, {bool klein = false}) async {
  File? f;
  if (klein && !s.demo) {
    try {
      f = await _datei(s, foto);
      if (f != null && await f.exists()) {
        final b = await f.tresorLesen();
        if (b != null) return b;
      }
    } catch (_) {} // ohne Ablage vom Server
  }
  final b = Uint8List.fromList((await s.api.datei('kataster/foto', {'stelle': stelle, 'foto': foto, if (klein) 't': '1'})).daten);
  try {
    await f?.tresorSchreiben(b); // nur verschlüsselt; ohne Schlüssel bleibt das Bild online
  } catch (_) {}
  return b;
}

final _nachgefuehrt = <String, String>{};
bool _laeuft = false;

/// Nach jedem Stand: fehlende Vorschaubilder laden. Ohne Einsatz auch Bilder entfernen, die es nicht mehr gibt; im Einsatz einer Übung
/// kann der Server nur eine Auswahl der Standorte nennen.
Future<void> katasterBilderSync(IncStore s) async {
  if (_laeuft || s.demo || !s.api.neu) return;
  final soll = <String, String>{
    for (final p in s.places)
      if (p['stelle'] is Map)
        for (final f in jl(jm(p['stelle'])['fotos']))
          if (_kennung.hasMatch(js(f['id']))) js(f['id']): js(p['guid']),
  };
  final ohne = s.inc == null, stand = '$ohne|${(soll.keys.toList()..sort()).join(',')}';
  if (_nachgefuehrt[s.acc.id] == stand) return;
  _laeuft = true;
  try {
    final ordner = Directory(katasterOrdner((await getApplicationSupportDirectory()).path, s.acc.id)), da = <String>{};
    if (await ordner.exists()) {
      for (final f in ordner.listSync().whereType<File>()) {
        final id = f.uri.pathSegments.last.replaceFirst('.bin', '');
        soll.containsKey(id) || !ohne ? da.add(id) : await f.delete();
      }
    }
    await jedenFuerSich(soll.entries.take(katasterBilderHoechstens).where((e) => !da.contains(e.key)), (e) async {
      if (!s.closed) await katasterBild(s, e.value, e.key, klein: true);
    });
    if (!s.closed) _nachgefuehrt[s.acc.id] = stand;
  } catch (_) {
    // ohne Verbindung: beim nächsten Stand erneut
  } finally {
    _laeuft = false;
  }
}

/// Nach dem Abmelden fängt das Konto von vorne an
void katasterBilderVergessen(String konto) => _nachgefuehrt.remove(konto);
