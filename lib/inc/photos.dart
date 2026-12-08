// Fotos mit Standort (Issue #305, im Web einsatz/fotos.js): Fenster «Fotos» mit Galerie, Aufnahme über image_picker (Kamera oder Galerie),
// Kartenebene mit Vorschaubild und Blickkegel, Grossansicht mit Blättern, Teilen, Bemerkung und Löschen.
// Das Gerät verkleinert über image_picker (längste Seite st.photos.px, JPEG-Qualität st.photos.q); das Vorschaubild macht der Server (phPrep),
// weil dart:ui kein JPEG schreibt. Mitgesendet werden Standort (frisch abgefragt, sonst der letzte bekannte), Genauigkeit und Blickrichtung
// (Kompass wie der Richtungskegel #317, sonst Bewegungsrichtung des GPS), beides abwählbar. Ohne Verbindung wartet das Foto als Datei
// (App-Support-Ordner phq_<Konto>) und geht nach dem nächsten Polling nach. Bilder holt photo/get mit Token und behält sie im Speicher (Vorschaubilder).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/material.dart' as m show Text;
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../api.dart';
import '../i18n.dart';
import 'ctx.dart';
import 'heading.dart';
import 'store.dart';
import 'util.dart';

/// Vorschaubilder (t) bzw. Fotos im Speicher; Schlüssel Konto:Einsatz:id:t
final _phMem = <String, Future<Uint8List>>{};
int? _phMemInc;

/// zuletzt gesehenes Foto je Einsatz (Zähler am Kartenknopf); beim ersten Stand gelten die vorhandenen als gesehen
final _phSeen = <int, int>{};

extension IncPhotos on IncStore {
  J? get _ph => st?['photos'] is Map ? jm(st!['photos']) : null;
  bool get phOn => inc != null && feat('photos') && _ph != null;
  List<J> get phList => phOn ? jl(_ph!['list']) : <J>[];
  int get phPx => ji(_ph?['px']) ?? 1600;
  int get phQ => ji(_ph?['q']) ?? 75;
  bool phCan(J p) => ji(p['uid']) == uid || canManage;
  String phWho(J p) => ji(p['uid']) == uid ? trn('Du')! : (js(p['name']).isEmpty ? trn('Einsatzkraft')! : js(p['name']));

  int get phNew {
    final id = ji(inc?['id']);
    if (id == null) return 0;
    final mx = phList.fold<int>(0, (a, p) => math.max(a, ji(p['id']) ?? 0));
    final s = _phSeen.putIfAbsent(id, () => mx);
    return phList.where((p) => (ji(p['id']) ?? 0) > s && ji(p['uid']) != uid).length;
  }

  void phMarkSeen() {
    final id = ji(inc?['id']);
    if (id != null) _phSeen[id] = phList.fold<int>(0, (a, p) => math.max(a, ji(p['id']) ?? 0));
  }

  /// Bild über photo/get (im Demo-Modus als Data-URL über die Route)
  Future<Uint8List> phBytes(int id, {bool thumb = false}) {
    final iid = ji(inc?['id']);
    if (iid != _phMemInc) {
      _phMem.clear();
      _phMemInc = iid;
    }
    final k = '${acc.id}:$iid:$id:${thumb ? 't' : ''}';
    Future<Uint8List> load() async {
      if (demo) {
        final r = await api.call('photo/get', query: {'id': '$id', if (thumb) 't': '1'});
        return base64Decode(js(r['src']).split(',').last);
      }
      final r = await http.get(api.uri('photo/get', {'id': '$id', if (thumb) 't': '1'}), headers: {'X-Token': api.token ?? '', 'User-Agent': appUa}).timeout(const Duration(seconds: 60));
      if (r.statusCode != 200) {
        String m = 'Fehler ${r.statusCode}';
        try {
          m = '${jsonDecode(utf8.decode(r.bodyBytes))['error']}';
        } catch (_) {}
        throw ApiError(m, r.statusCode);
      }
      return r.bodyBytes;
    }

    if (!thumb) return load(); // grosse Fotos nicht behalten
    return _phMem[k] ??= load().catchError((Object e) {
      _phMem.remove(k);
      throw e;
    });
  }

  // ---------- Warteschlange ohne Verbindung ----------
  Future<Directory> _phqDir() async {
    final d = Directory('${(await getApplicationSupportDirectory()).path}/phq_${acc.id}');
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  Future<int> phQueued() async {
    try {
      return (await _phqDir()).listSync().whereType<File>().where((f) => f.path.endsWith('.json')).length;
    } catch (_) {
      return 0;
    }
  }

  Future<void> phSend(J body) async {
    try {
      await api.call('incident/photo', body: body, timeout: const Duration(seconds: 90));
      toast(trn('Foto gesendet.')!);
      await poll();
    } on ApiError catch (e) {
      if (!e.offline || demo) rethrow;
      await File('${(await _phqDir()).path}/${DateTime.now().millisecondsSinceEpoch}.json').writeAsString(jsonEncode(body));
      toast(trn('Keine Verbindung: das Foto wird gesendet, sobald die Verbindung zurück ist.')!, 'info');
      ping();
    }
  }

  /// nach jedem Polling mit Verbindung (store.dart)
  Future<void> phFlush() async {
    if (_phFlushing || inc == null || demo) return;
    _phFlushing = true;
    var n = 0;
    try {
      final fs = (await _phqDir()).listSync().whereType<File>().where((f) => f.path.endsWith('.json')).toList()..sort((a, b) => a.path.compareTo(b.path));
      for (final f in fs) {
        J? b;
        try {
          b = jm(jsonDecode(await f.readAsString()));
        } catch (_) {}
        if (b == null || b.isEmpty) {
          f.deleteSync();
          continue;
        }
        try {
          await api.call('incident/photo', body: b, timeout: const Duration(seconds: 90));
          f.deleteSync();
          n++;
        } on ApiError catch (e) {
          if (e.offline) break;
          f.deleteSync();
          toast('${trn('Foto nicht nachgesendet:')} ${e.message}', 'err');
        }
      }
    } catch (_) {
    } finally {
      _phFlushing = false;
    }
    if (n > 0) {
      toast(n == 1 ? trn('Ein Foto nachgesendet.')! : '$n ${trn('Fotos nachgesendet.')}');
      unawaited(poll());
    }
  }
}

bool _phFlushing = false;

/// Vorschaubild bzw. Foto aus photo/get
class PhImg extends StatelessWidget {
  const PhImg({super.key, required this.s, required this.id, this.thumb = true, this.fit = BoxFit.cover});
  final IncStore s;
  final int id;
  final bool thumb;
  final BoxFit fit;
  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
      future: s.phBytes(id, thumb: thumb),
      builder: (c, r) => r.hasData
          ? Image.memory(r.data!, fit: fit, gaplessPlayback: true)
          : Container(
              color: const Color(0xFF26333B),
              alignment: Alignment.center,
              child: r.hasError ? const Icon(Icons.broken_image, color: Colors.white54) : const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))));
}

String phTm(IncStore s, num t) => s.now - t > 72000 ? fmtDT(t) : fmtHM(t);
String phDirTxt(num d) => '${d.round() % 360}° ${const ['N', 'NO', 'O', 'SO', 'S', 'SW', 'W', 'NW'][(d / 45).round() % 8]}';

/// Blickkegel 40 m, ±25°
List<LatLng> phWedge(LatLng p, double dir) {
  const r = 40.0;
  final c = math.cos(p.latitude * math.pi / 180), out = [p];
  for (var a = -25; a <= 25; a += 5) {
    final b = (dir + a) * math.pi / 180;
    out.add(LatLng(p.latitude + r * math.cos(b) / 111320, p.longitude + r * math.sin(b) / (111320 * c)));
  }
  return out;
}

/// Kartenebene «Fotos» (Kategorie ph): Blickkegel und Vorschaubild; Antippen öffnet die Grossansicht
List<Widget> photoLayers(IncStore s, MapCtl map) {
  if (!s.phOn || !s.vis('ph')) return const [];
  final ps = s.phList.where((p) => llOf(p) != null).toList();
  if (ps.isEmpty) return const [];
  final ws = ps.where((p) => jd(p['dir']) != null).toList();
  return [
    if (ws.isNotEmpty)
      PolygonLayer(
          polygons: ws
              .map((p) => Polygon(points: phWedge(llOf(p)!, jd(p['dir'])!), color: const Color(0x47F59E0B), borderColor: const Color(0xFFF59E0B), borderStrokeWidth: 1))
              .toList()),
    MarkerLayer(
        markers: ps
            .map((p) => Marker(
                point: llOf(p)!,
                width: 40,
                height: 40,
                child: GestureDetector(
                    onTap: () => phOpen(map.ctx, s, map, ji(p['id'])!),
                    child: Container(
                        decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(7), border: Border.all(color: const Color(0xFFF59E0B), width: 3), boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 4)]),
                        child: ClipRRect(borderRadius: BorderRadius.circular(4), child: PhImg(s: s, id: ji(p['id'])!))))))
            .toList()),
  ];
}

/// Fenster «Fotos»
class PhotosPanel extends StatefulWidget {
  const PhotosPanel({super.key, required this.s, required this.map});
  final IncStore s;
  final MapCtl map;
  @override
  State<PhotosPanel> createState() => _PhotosPanelState();
}

class _PhotosPanelState extends State<PhotosPanel> {
  int _q = 0;
  IncStore get s => widget.s;

  @override
  void initState() {
    super.initState();
    s.addListener(_qSync);
    _qSync();
  }

  @override
  void dispose() {
    s.removeListener(_qSync);
    super.dispose();
  }

  Future<void> _qSync() async {
    final n = await s.phQueued();
    if (mounted && n != _q) setState(() => _q = n);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: s,
      builder: (c, _) {
        s.phMarkSeen();
        final l = s.phList, ph = s.st?['photos'] is Map ? jm(s.st!['photos']) : const <String, dynamic>{};
        final used = (jn(ph['used']) ?? 0) / 1048576, mb = ji(ph['mb']) ?? 0;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          PanelHead('Fotos', onClose: () => widget.map.openPanel(null)),
          if (_q > 0)
            Container(
                margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(color: const Color(0xFFFFF4D6), borderRadius: BorderRadius.circular(6)),
                child: Text(_q == 1 ? '⏳ Ein Foto wartet auf die Verbindung und wird nachgesendet.' : '⏳ $_q Fotos warten auf die Verbindung und werden nachgesendet.',
                    style: const TextStyle(color: Color(0xFF5C4400), fontSize: 13))),
          Expanded(
              child: l.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(12), child: Mut('Noch keine Fotos. Halte Beobachtungen vor Ort fest: Kleidungsstück am Ufer, Treibgut, Gefahrenstelle, Zugang.'))
                  : GridView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 120, mainAxisSpacing: 6, crossAxisSpacing: 6, childAspectRatio: .78),
                      itemCount: l.length,
                      itemBuilder: (c, n) {
                        final p = l[n];
                        return InkWell(
                            onTap: () => phOpen(widget.map.ctx, s, widget.map, ji(p['id'])!),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                              AspectRatio(aspectRatio: 1, child: ClipRRect(borderRadius: BorderRadius.circular(6), child: PhImg(s: s, id: ji(p['id'])!))),
                              const SizedBox(height: 2),
                              m.Text('${s.phWho(p)} ${phTm(s, jn(p['at']) ?? 0)}${p['lat'] == null ? ' · ${trn('ohne Standort')}' : ''}',
                                  maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
                            ]));
                      })),
          Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 4), child: Mut('${l.length} ${l.length == 1 ? 'Foto' : 'Fotos'} · Speicher ${used.toStringAsFixed(used < 10 ? 1 : 0)} von $mb MB', size: 11)),
          SafeArea(
              top: false,
              child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: Row(children: [
                    Expanded(child: FilledButton.icon(onPressed: () => phCapture(widget.map.ctx, s), icon: const Icon(Icons.photo_camera), label: const Text('Foto aufnehmen'))),
                    const SizedBox(width: 6),
                    IconButton.outlined(onPressed: () => phCapture(widget.map.ctx, s, gallery: true), icon: const Icon(Icons.photo_library), tooltip: trn('Aus der Galerie')),
                  ]))),
        ]);
      });
}

/// Foto aufnehmen bzw. aus der Galerie wählen, Angaben bestätigen, senden
Future<void> phCapture(BuildContext c, IncStore s, {bool gallery = false}) async {
  if (!s.phOn) return;
  // Blickrichtung: Kompass kurz einschalten und den Wert beim Auslösen merken (während die Kamera offen ist, ist die App im Hintergrund)
  headingWatch(true);
  if (headingN.value == null) {
    for (var n = 0; n < 7 && headingN.value == null; n++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
  final hd0 = gallery ? null : (headingN.value ?? gpsHeading(s.devPos));
  Position? pos;
  if (!gallery) {
    unawaited(Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 30))).then<void>((p) => pos = p, onError: (_) {}));
  }
  final at = (DateTime.now().millisecondsSinceEpoch / 1000).floor(), incId = ji(s.inc?['id']);
  XFile? f;
  try {
    f = await ImagePicker().pickImage(source: gallery ? ImageSource.gallery : ImageSource.camera, maxWidth: s.phPx.toDouble(), maxHeight: s.phPx.toDouble(), imageQuality: s.phQ);
  } catch (e) {
    s.fail(e);
    return;
  }
  if (f == null || !c.mounted) return;
  final bytes = await f.readAsBytes();
  final hd = gallery ? null : (headingN.value ?? hd0);
  if (!c.mounted) return;
  final note = TextEditingController();
  var loc = !gallery, dir = hd != null;
  Timer? tm;
  final ok = await showDialog<bool>(
      context: c,
      builder: (d) => StatefulBuilder(builder: (d, set) {
            tm ??= Timer.periodic(const Duration(milliseconds: 600), (_) {
              if (pos != null) {
                tm?.cancel();
                if (d.mounted) set(() {});
              }
            });
            final p = pos ?? (gallery ? null : s.devPos), has = p != null && (p.latitude != 0 || p.longitude != 0);
            return AlertDialog(
                title: const Text('Foto senden'),
                scrollable: true,
                content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  ConstrainedBox(constraints: const BoxConstraints(maxHeight: 260), child: ClipRRect(borderRadius: BorderRadius.circular(6), child: Image.memory(bytes, fit: BoxFit.contain))),
                  const SizedBox(height: 8),
                  TextField(controller: note, maxLength: 500, decoration: InputDecoration(labelText: trn('Bemerkung (optional)'), hintText: trn('z. B. Jacke am Ufer, Zugang über Treppe'))),
                  CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: has && loc,
                      onChanged: has ? (v) => set(() => loc = v == true) : null,
                      title: Text(gallery
                          ? 'Aus der Galerie: ohne Standort'
                          : has
                              ? 'Standort mitsenden (${s.fc(p.latitude, p.longitude)}${p.accuracy > 0 ? ', ±${p.accuracy.round()} m' : ''})'
                              : 'Standort wird bestimmt …')),
                  if (hd != null)
                    CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: dir,
                        onChanged: (v) => set(() => dir = v == true),
                        title: Text('Blickrichtung mitsenden (${phDirTxt(hd)})')),
                ]),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Verwerfen')),
                  FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Senden')),
                ]);
          }));
  tm?.cancel();
  if (ok != true) return;
  final p = pos ?? (gallery ? null : s.devPos), has = p != null && (p.latitude != 0 || p.longitude != 0);
  try {
    await s.phSend({
      'data': base64Encode(bytes),
      'at': at,
      'inc': ?incId,
      'note': note.text.trim(),
      if (loc && has) ...{'lat': p.latitude, 'lon': p.longitude, if (p.accuracy > 0) 'acc': p.accuracy.round()},
      if (dir && hd != null) 'dir': hd.round() % 360,
    });
  } catch (e) {
    s.fail(e);
  }
}

/// Grossansicht ab einem Foto (Blättern durch alle)
Future<void> phOpen(BuildContext c, IncStore s, MapCtl map, int id) async {
  final l = s.phList, n = l.indexWhere((p) => ji(p['id']) == id);
  if (n < 0) return;
  await Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => _PhView(s: s, map: map, list: l, start: n)));
}

class _PhView extends StatefulWidget {
  const _PhView({required this.s, required this.map, required this.list, required this.start});
  final IncStore s;
  final MapCtl map;
  final List<J> list;
  final int start;
  @override
  State<_PhView> createState() => _PhViewState();
}

class _PhViewState extends State<_PhView> {
  late final _pc = PageController(initialPage: widget.start);
  late int _n = widget.start;
  IncStore get s => widget.s;

  @override
  void dispose() {
    _pc.dispose();
    super.dispose();
  }

  J? get _cur {
    final id = ji(widget.list[_n]['id']);
    return s.phList.where((p) => ji(p['id']) == id).firstOrNull; // aktueller Stand (Bemerkung geändert, gelöscht)
  }

  Future<void> _share(J p) async {
    try {
      final b = await s.phBytes(ji(p['id'])!);
      final f = File('${(await getTemporaryDirectory()).path}/foto-${s.inc?['id']}-${p['id']}.jpg');
      await f.writeAsBytes(b);
      await SharePlus.instance.share(ShareParams(files: [XFile(f.path, mimeType: 'image/jpeg')], title: trn('Foto')));
    } catch (e) {
      s.fail(e);
    }
  }

  Future<void> _note(J p) async {
    final v = await inputDlg(context, 'Bemerkung zum Foto', label: 'Bemerkung', value: js(p['note']));
    if (v == null) return;
    await s.act('incident/photo/save', {'id': p['id'], 'note': v.trim()});
  }

  Future<void> _remove(J p) async {
    if (!await confirmDlg(context, 'Das Foto wird für alle gelöscht.', title: 'Foto löschen?', ok: 'Löschen', danger: true)) return;
    if (await s.act('incident/photo/remove', {'id': p['id']}, 'Foto gelöscht.') != null && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: s,
      builder: (c, _) {
        final p = _cur;
        return Scaffold(
            backgroundColor: Colors.black,
            appBar: AppBar(
                backgroundColor: Colors.black,
                foregroundColor: Colors.white,
                title: p == null ? const Text('Foto gelöscht') : m.Text('${s.phWho(p)} · ${phTm(s, jn(p['at']) ?? 0)}', style: const TextStyle(fontSize: 16)),
                actions: [
                  if (p != null) IconButton(onPressed: () => _share(p), icon: const Icon(Icons.share), tooltip: trn('Teilen')),
                  if (p != null && s.phCan(p)) IconButton(onPressed: () => _note(p), icon: const Icon(Icons.edit_note), tooltip: trn('Bemerkung')),
                  if (p != null && s.phCan(p)) IconButton(onPressed: () => _remove(p), icon: const Icon(Icons.delete_outline), tooltip: trn('Löschen')),
                ]),
            body: Column(children: [
              Expanded(
                  child: PageView.builder(
                      controller: _pc,
                      itemCount: widget.list.length,
                      onPageChanged: (n) => setState(() => _n = n),
                      itemBuilder: (c, n) => InteractiveViewer(
                          maxScale: 5,
                          child: Center(
                              child: FutureBuilder<Uint8List>(
                                  future: s.phBytes(ji(widget.list[n]['id'])!),
                                  builder: (c, r) => r.hasData
                                      ? Image.memory(r.data!, fit: BoxFit.contain)
                                      : r.hasError
                                          ? Padding(padding: const EdgeInsets.all(24), child: Text('${r.error}', style: const TextStyle(color: Colors.white70)))
                                          : PhImg(s: s, id: ji(widget.list[n]['id'])!, fit: BoxFit.contain)))))),
              if (p != null)
                SafeArea(
                    top: false,
                    child: Container(
                        width: double.infinity,
                        color: const Color(0xFF111A20),
                        padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                          if (js(p['note']).isNotEmpty) m.Text(js(p['note']), style: const TextStyle(color: Colors.white, fontSize: 15)),
                          Text(
                              '${llOf(p) != null ? '${s.fc(p['lat'], p['lon'])}${jd(p['acc']) != null ? ' · ±${jd(p['acc'])!.round()} m' : ''}' : 'Ohne Standort'}${jd(p['dir']) != null ? ' · Blickrichtung ${phDirTxt(jd(p['dir'])!)}' : ''} · ${_n + 1} von ${widget.list.length}',
                              style: const TextStyle(color: Colors.white70, fontSize: 12)),
                          if (llOf(p) != null)
                            Wrap(spacing: 8, children: [
                              TextButton.icon(
                                  onPressed: () {
                                    Navigator.pop(context);
                                    if (!s.vis('ph')) s.setVis(['ph'], true);
                                    widget.map.centerOn(llOf(p)!, zoom: 17);
                                  },
                                  icon: const Icon(Icons.map),
                                  label: const Text('Auf der Karte')),
                              if (s.feat('nav'))
                                TextButton.icon(onPressed: () => navTo(context, s, jd(p['lat'])!, jd(p['lon'])!, trn('Foto')!), icon: const Icon(Icons.navigation), label: const Text('Navigieren')),
                            ]),
                        ]))),
            ]));
      });
}
