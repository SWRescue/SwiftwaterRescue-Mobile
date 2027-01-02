// Gefahrenkataster der nativen Einsatz-App (SWRescue/SwiftwaterRescue#402): Angaben einer Stelle im Blatt der Karte (jetzige
// Beurteilung, Stufen, Fotos, Kontrolle), Stelle vorschlagen und Stand der eigenen Vorschläge. Regeln: gefahrenkataster_regeln.dart.
// Freigeben und beurteilen kann nur die Verwaltung in der Web-App.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart' hide Text;
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';

import '../api.dart';
import '../i18n.dart';
import 'ctx.dart';
import 'fahrten.dart' show fehlerText, hinweis;
import 'gefahrenkataster_fotos.dart';
import 'gefahrenkataster_regeln.dart';
import 'hydro.dart' show hyName;
import 'store.dart';
import 'util.dart';

const _farben = {Stellenton.info: Color(0xFF8A8F98), Stellenton.gut: Color(0xFF16A34A), Stellenton.warnung: Color(0xFFFF8A00), Stellenton.ernst: Color(0xFFD62828)};
Color stellenfarbe(Stellenton t) => _farben[t]!;

/// Höchstens so viele neue Fotos je Vorschlag, wie auf dem Server
const vorschlagFotos = 3;

String _zwei(int n) => n.toString().padLeft(2, '0');
String _tag(DateTime d) => '${_zwei(d.day)}.${_zwei(d.month)}.${d.year}';
String _tagText(Object? iso) {
  final d = DateTime.tryParse(js(iso))?.toLocal();
  return d == null ? '' : _tag(d);
}

// ---------- Karte ----------

/// Schild auf der Karte nach der jetzigen Beurteilung: Ring und Zeichen heben hervor, was jetzt gefährlich ist, nicht Beurteiltes ist blass
Widget stellenSchild(Widget schild, Stellenurteil? u) => switch (u?.ton) {
      null || Stellenton.gut => schild,
      Stellenton.info => Opacity(opacity: .55, child: schild),
      final ton => Stack(clipBehavior: Clip.none, children: [
          Container(
              key: ValueKey('stelle-${ton.name}'),
              padding: const EdgeInsets.all(1),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border.all(color: stellenfarbe(ton), width: 3)),
              child: schild),
          if (ton == Stellenton.ernst)
            Positioned(
                right: -6,
                top: -7,
                child: Container(
                    width: 15,
                    height: 15,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: stellenfarbe(ton), shape: BoxShape.circle, border: Border.all(color: Colors.white)),
                    child: const Text('!', style: TextStyle(color: Colors.white, fontSize: 10, height: 1, fontWeight: FontWeight.w900)))),
        ]),
    };

// ---------- Blatt ----------

List<(String, Color?)> stellenChips(J stelle, Stellenurteil u) => [
      (stellenurteile[u.beurteilung] ?? u.beurteilung, stellenfarbe(u.ton)),
      (stellenart(stelle['gruppe'], stelle['art']), null),
    ];

/// Hinweis, wenn die Beurteilung nicht auf einer aktuellen Messung beruht
String stellenHinweis(Stellenurteil? u) => switch (u?.grund) {
      'OhneMesswert' => 'Kein aktueller Messwert: Es gilt die strengste Stufe.',
      'Geschaetzt' => 'Der Messwert ist geschätzt, die Station misst zurzeit nicht.',
      _ => '',
    };

/// Hinweis, wenn die Stelle seit einem Hochwasser nicht kontrolliert ist (SWRescue/SwiftwaterRescue#403)
String stellenHochwasser(J stelle) {
  final tag = _tagText(stelle['hochwasserOhneKontrolle']);
  return tag.isEmpty ? '' : tr('Seit dem Hochwasser vom {0} nicht kontrolliert.').replaceAll('{0}', tag);
}

List<(String, String)> stellenAngaben(J stelle) {
  final m = jm(stelle['messwert']), wert = jd(m['wert']), zeit = DateTime.tryParse(js(m['zeit']));
  final tag = _tagText(stelle['kontrolliert']);
  return [
    if (jl(stelle['stufen']).isNotEmpty && wert != null && zeit != null) ('Letzter Messwert', '${tr(stellenwert(stelle['messgroesse'], wert))} (${fmtDT(zeit.millisecondsSinceEpoch / 1000)})'),
    ('Gewässerabschnitt', js(stelle['abschnitt'])),
    ('Ufer', stellenufer[stelle['ufer']] ?? ''),
    ('Kontrolliert', tag.isEmpty ? 'noch nie' : tag),
  ];
}

/// Stufen der Stelle, die geltende hervorgehoben
class Stellenstufen extends StatefulWidget {
  const Stellenstufen({super.key, required this.s, required this.stelle, required this.urteil});
  final IncStore s;
  final J stelle;
  final Stellenurteil urteil;
  @override
  State<Stellenstufen> createState() => _StellenstufenState();
}

class _StellenstufenState extends State<Stellenstufen> {
  @override
  void initState() {
    super.initState();
    // Name der Messstation; ohne Verbindung bleibt ihre Kennung stehen
    if (js(widget.stelle['stationId']).isNotEmpty && widget.s.hyStation(js(widget.stelle['stationId'])) == null) {
      unawaited(widget.s.hyLoadAll().then<void>((_) {
        if (mounted) setState(() {});
      }, onError: (_) {}));
    }
  }

  @override
  Widget build(BuildContext context) {
    final x = widget.stelle, u = widget.urteil, id = js(x['stationId']), station = widget.s.hyStation(id);
    final stufen = jl(x['stufen']).where((z) => jd(z['ab']) != null).toList()..sort((a, b) => jd(a['ab'])!.compareTo(jd(b['ab'])!));
    return Column(key: const Key('stellenstufen'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 10),
      Mut('${tr('Stufen nach der Messstation')} ${station == null ? id : hyName(station)}'),
      for (final z in stufen)
        () {
          final gilt = u.ab != null && u.ab == jd(z['ab']);
          final stil = TextStyle(fontWeight: gilt ? FontWeight.bold : null), ton = Stellenurteil(js(z['beurteilung']), '').ton;
          return Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(flex: 2, child: Text('${tr('ab')} ${tr(stellenwert(x['messgroesse'], jd(z['ab'])!))}', style: stil)),
                const SizedBox(width: 8),
                Expanded(
                    flex: 3,
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Padding(padding: const EdgeInsets.only(top: 5, right: 6), child: Icon(Icons.circle, size: 10, color: stellenfarbe(ton))),
                      Expanded(child: Text('${tr(stellenurteile[z['beurteilung']] ?? js(z['beurteilung']))}${gilt ? ' (${tr('gilt jetzt')})' : ''}', style: stil)),
                    ])),
              ]));
        }(),
    ]);
  }
}

/// Bild der Stelle oder eines Einsatzfotos; lädt nur einmal, auch wenn die Karte neu zeichnet
class _Bild extends StatefulWidget {
  const _Bild({super.key, required this.laden, this.fit = BoxFit.cover, this.ersatz});
  final Future<Uint8List> Function() laden;
  final BoxFit fit;
  final Widget? ersatz;
  @override
  State<_Bild> createState() => _BildState();
}

class _BildState extends State<_Bild> {
  late final Future<Uint8List> _f = widget.laden();
  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
      future: _f,
      builder: (c, r) => r.hasData
          ? Image.memory(r.data!, fit: widget.fit, gaplessPlayback: true, errorBuilder: (_, _, _) => const Icon(Icons.broken_image))
          : r.hasError
              ? widget.ersatz ?? const Center(child: Icon(Icons.image_not_supported_outlined))
              : const Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))));
}

/// Fotos der Stelle als Vorschaubilder; Antippen zeigt das Bild gross
class Stellenfotos extends StatelessWidget {
  const Stellenfotos({super.key, required this.s, required this.place});
  final IncStore s;
  final J place;

  String _text(J f) => [_tagText(f['aufnahme']), if (jd(f['abfluss']) case final q?) stellenwert('Abfluss', q)].where((x) => x.isNotEmpty).join(', ');

  void _gross(BuildContext c, String id, String text) => Navigator.of(c).push(MaterialPageRoute<void>(
      builder: (_) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, title: Text('${js(place['name'])} · $text', style: const TextStyle(fontSize: 16))),
          body: SizedBox.expand(
              child: InteractiveViewer(
                  maxScale: 5,
                  child: _Bild(
                      laden: () => katasterBild(s, js(place['guid']), id),
                      fit: BoxFit.contain,
                      // ohne Verbindung wenigstens das Vorschaubild vom Gerät
                      ersatz: _Bild(laden: () => katasterBild(s, js(place['guid']), id, klein: true), fit: BoxFit.contain)))))));

  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Wrap(key: const Key('stellenfotos'), spacing: 8, runSpacing: 8, children: [
        for (final f in jl(jm(place['stelle'])['fotos']))
          SizedBox(
              width: 104,
              child: Semantics(
                  button: true,
                  label: '${tr('Foto')} ${_text(f)}',
                  excludeSemantics: true,
                  child: InkWell(
                      onTap: () => _gross(context, js(f['id']), _text(f)),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        SizedBox(
                            width: 104,
                            height: 78,
                            child: ClipRRect(borderRadius: BorderRadius.circular(6), child: _Bild(key: ValueKey(f['id']), laden: () => katasterBild(s, js(place['guid']), js(f['id']), klein: true)))),
                        Mut(_text(f).replaceFirst(', ', '\n'), size: 12),
                      ])))),
      ]));
}

/// Weiterführendes zu einer Stelle im Blatt: Stufen und Fotos
List<Widget> stellenTeile(IncStore s, J place, Stellenurteil u) {
  final x = jm(place['stelle']);
  return [
    if (jl(x['stufen']).isNotEmpty) Stellenstufen(key: ValueKey('stufen-${place['id']}'), s: s, stelle: x, urteil: u),
    if (jl(x['fotos']).isNotEmpty) Stellenfotos(s: s, place: place),
  ];
}

// ---------- Vorschlagen ----------

/// Vorschlagen geht ohne laufenden Einsatz, auf dem neuen Server und im Demo
bool katasterAn(IncStore s) => s.inc == null && s.st != null && s.feat('place') && s.funktion('org.gefahrenkataster') && (s.demo || s.api.neu);

/// Nach jedem gesendeten Vorschlag erhöht
final vorschlagStand = ValueNotifier(0);

/// Seite «Stelle vorschlagen»; einsatzfoto: eigenes Foto aus einem beendeten Einsatz (Form von kataster/einsatzfotos), der Server kopiert es
Future<void> stelleVorschlagen(BuildContext c, IncStore s, LatLng ort, {J? einsatzfoto}) async {
  if (await Navigator.of(c).push(MaterialPageRoute<bool>(builder: (_) => StellenvorschlagSeite(s: s, ort: ort, einsatzfoto: einsatzfoto))) != true) return;
  vorschlagStand.value++;
  s.toast('Danke, der Vorschlag ist eingegangen. Seinen Stand siehst du im Menü unter «Gefahrenkataster».');
}

class StellenvorschlagSeite extends StatefulWidget {
  const StellenvorschlagSeite({super.key, required this.s, required this.ort, this.einsatzfoto});
  final IncStore s;
  final LatLng ort;
  final J? einsatzfoto;
  @override
  State<StellenvorschlagSeite> createState() => _StellenvorschlagSeiteState();
}

class _StellenvorschlagSeiteState extends State<StellenvorschlagSeite> {
  final _name = TextEditingController(), _text = TextEditingController();
  String _gruppe = 'Gefahr', _art = 'wehr';
  String? _ufer, _fehler;
  final _fotos = <({Uint8List bild, Uint8List vorschau, DateTime aufnahme})>[];
  bool _liest = false, _sendet = false;

  @override
  void dispose() {
    _name.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _foto(ImageSource quelle) async {
    if (_liest || _fotos.length >= vorschlagFotos) return;
    setState(() => _liest = true);
    try {
      final f = await ImagePicker().pickImage(source: quelle, maxWidth: 1600, maxHeight: 1600, imageQuality: 90);
      if (f == null) return;
      final b = await compute(katasterfotoAufbereiten, await f.readAsBytes());
      if (!mounted) return;
      if (b == null) return hinweis(context, 'Nur JPEG-Fotos sind möglich.', fehler: true);
      // Ohne Aufnahmezeit im Bild (Kamera der App, bereinigtes Foto) gilt jetzt; das Datum steht beim Foto
      final jetzt = DateTime.now(), zeit = b.aufnahme;
      setState(() => _fotos.add((bild: b.bild, vorschau: b.vorschau, aufnahme: zeit == null || zeit.isAfter(jetzt) ? jetzt : zeit)));
    } catch (_) {
      if (mounted) hinweis(context, 'Kein Zugriff auf Kamera oder Fotos.', fehler: true);
    } finally {
      if (mounted) setState(() => _liest = false);
    }
  }

  Future<void> _senden() async {
    setState(() => (_sendet = true, _fehler = null));
    final e = widget.einsatzfoto, name = _name.text.trim(), text = _text.text.trim();
    try {
      await widget.s.api.call('kataster/vorschlagen',
          timeout: const Duration(seconds: 90),
          body: {
            'gruppe': _gruppe,
            'art': _art,
            'name': name.isEmpty ? tr(stellenart(_gruppe, _art)) : name,
            'ufer': _ufer,
            'beschreibung': text.isEmpty ? null : text,
            'breite': widget.ort.latitude,
            'laenge': widget.ort.longitude,
            'fotos': [
              for (final f in _fotos) {'bild': base64Encode(f.bild), 'vorschau': base64Encode(f.vorschau), 'aufnahme': f.aufnahme.toUtc().toIso8601String()},
            ],
            'einsatzfoto': e == null ? null : {'einsatzId': e['einsatzId'], 'fotoId': e['fotoId']},
          });
      if (mounted) Navigator.pop(context, true);
    } catch (x) {
      if (mounted) setState(() => (_sendet = false, _fehler = fehlerText(x)));
    }
  }

  Widget _wahl<T>(String label, Key key, T wert, Map<T, String> werte, ValueChanged<T> on) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: DropdownButtonFormField<T>(
          key: key,
          initialValue: wert,
          isExpanded: true,
          decoration: InputDecoration(labelText: trn(label), border: const OutlineInputBorder()),
          items: [for (final e in werte.entries) DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis))],
          onChanged: _sendet ? null : (v) => setState(() => on(v as T))));

  @override
  Widget build(BuildContext context) {
    final s = widget.s, voll = _fotos.length >= vorschlagFotos;
    return Scaffold(
        appBar: AppBar(title: const Text('Stelle vorschlagen')),
        body: SafeArea(
            child: ListView(padding: const EdgeInsets.all(16), children: [
          const Mut('Gefahr oder Zugang am Gewässer melden. Die Stelle erscheint erst auf der Karte, wenn die Verwaltung sie freigibt.'),
          if (s.fc(widget.ort.latitude, widget.ort.longitude) case final k when k.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Mut('${tr('Ort')}: $k')),
          const SizedBox(height: 8),
          SegmentedButton<String>(
              key: const Key('vorschlag-gruppe'),
              showSelectedIcon: false,
              segments: [for (final e in stellengruppen.entries) ButtonSegment(value: e.key, label: Text(e.value))],
              selected: {_gruppe},
              onSelectionChanged: _sendet
                  ? null
                  : (v) => setState(() {
                        _gruppe = v.first;
                        _art = stellenarten[_gruppe]!.keys.first;
                      })),
          _wahl<String>('Art', ValueKey('vorschlag-art-$_gruppe'), _art, stellenarten[_gruppe]!, (v) => _art = v),
          TextField(controller: _name, maxLength: 80, decoration: InputDecoration(labelText: trn('Name'), helperText: trn('Leer: Die Art wird zum Namen.'), border: const OutlineInputBorder())),
          _wahl<String?>('Ufer', const Key('vorschlag-ufer'), _ufer, const {null: '–', ...stellenufer}, (v) => _ufer = v),
          TextField(
              controller: _text,
              maxLength: 2000,
              minLines: 2,
              maxLines: 6,
              keyboardType: TextInputType.multiline,
              decoration: InputDecoration(labelText: trn('Beschreibung'), border: const OutlineInputBorder())),
          if (widget.einsatzfoto case final e?)
            Padding(
                key: const Key('vorschlag-einsatzfoto'),
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 96, height: 72, child: ClipRRect(borderRadius: BorderRadius.circular(6), child: _einsatzbild(s, e))),
                  const SizedBox(width: 10),
                  const Expanded(child: Mut('Das Foto aus dem Einsatz wird kopiert. Die Kopie bleibt auch nach der Anonymisierung des Einsatzes.')),
                ])),
          if (_fotos.isNotEmpty)
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final (n, f) in _fotos.indexed)
                    SizedBox(
                        width: 120,
                        child: Column(children: [
                          ClipRRect(borderRadius: BorderRadius.circular(6), child: Image.memory(f.vorschau, width: 120, height: 90, fit: BoxFit.cover)),
                          Row(children: [
                            Expanded(child: Mut(_tag(f.aufnahme), size: 12)),
                            IconButton(tooltip: trn('Foto entfernen'), icon: const Icon(Icons.close, size: 20), onPressed: _sendet ? null : () => setState(() => _fotos.removeAt(n))),
                          ]),
                        ])),
                ])),
          Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            OutlinedButton.icon(onPressed: _liest || _sendet || voll ? null : () => _foto(ImageSource.camera), icon: const Icon(Icons.photo_camera), label: const Text('Foto aufnehmen')),
            OutlinedButton.icon(onPressed: _liest || _sendet || voll ? null : () => _foto(ImageSource.gallery), icon: const Icon(Icons.photo_library), label: const Text('Aus der Galerie')),
            if (_liest) const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
          ]),
          const Padding(padding: EdgeInsets.only(top: 6), child: Mut('Höchstens drei Fotos, auf denen niemand erkennbar ist.')),
          if (_fehler != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_fehler!, style: TextStyle(color: Theme.of(context).colorScheme.error, fontWeight: FontWeight.w600))),
          const SizedBox(height: 16),
          FilledButton(
              key: const Key('vorschlag-senden'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: _liest || _sendet ? null : _senden,
              child: Text(_sendet ? 'Wird gesendet …' : 'Vorschlag senden')),
        ])));
  }
}

Widget _einsatzbild(IncStore s, J f) => _Bild(
    key: ValueKey(f['fotoId']),
    laden: () async => Uint8List.fromList((await s.api.datei('kataster/einsatzfoto', {'einsatz': js(f['einsatzId']), 'foto': js(f['fotoId']), 't': '1'})).daten));

// ---------- Menü ohne Einsatz ----------

/// Karte «Gefahrenkataster» im Menü: vorschlagen, eigene Fotos der letzten Einsätze übernehmen, Stand der eigenen Vorschläge
Widget? katasterKarte(IncStore s, MapCtl map) => katasterAn(s) ? KatasterKarte(key: const Key('kataster-karte'), s: s, map: map) : null;

class KatasterKarte extends StatefulWidget {
  const KatasterKarte({super.key, required this.s, required this.map});
  final IncStore s;
  final MapCtl map;
  @override
  State<KatasterKarte> createState() => _KatasterKarteState();
}

class _KatasterKarteState extends State<KatasterKarte> {
  IncStore get s => widget.s;
  List<J> _liste = const [], _fotos = const [];
  String? _fehler;
  bool _weg = false, _alle = false;

  @override
  void initState() {
    super.initState();
    vorschlagStand.addListener(_laden);
    unawaited(_laden());
  }

  @override
  void dispose() {
    vorschlagStand.removeListener(_laden);
    super.dispose();
  }

  Future<void> _laden() async {
    try {
      final l = jl((await s.api.call('kataster/vorschlaege'))['data']);
      if (mounted) setState(() => (_liste = l, _fehler = null));
    } on ApiError catch (e) {
      // älterer Server ohne Gefahrenkataster
      if (mounted) setState(() => (_fehler = e.message, _weg = e.status == 404));
      return;
    } catch (_) {
      return;
    }
    try {
      final f = jl((await s.api.call('kataster/einsatzfotos'))['fotos']);
      if (mounted) setState(() => _fotos = f);
    } catch (_) {} // die Fotos sind nur ein Angebot
  }

  Future<void> _neu() async {
    widget.map.closeMenu();
    final c = widget.map.ctx, p = await widget.map.pickPoint('Ort der Stelle auf der Karte antippen');
    if (p != null && c.mounted) await stelleVorschlagen(c, s, p);
  }

  void _uebernehmen(J f) {
    final p = llOf(f);
    if (p == null) return;
    final c = widget.map.ctx;
    widget.map.closeMenu();
    unawaited(stelleVorschlagen(c, s, p, einsatzfoto: f));
  }

  Widget _titel(String t) => Padding(padding: const EdgeInsets.only(top: 10, bottom: 2), child: Text(t, style: const TextStyle(fontWeight: FontWeight.bold)));

  @override
  Widget build(BuildContext context) {
    if (_weg) return const SizedBox.shrink();
    final zeigen = _alle ? _liste : _liste.take(3).toList();
    return MCard(title: 'Gefahrenkataster', buttons: [OutlinedButton(onPressed: _neu, child: const Text('Stelle vorschlagen'))], children: [
      const Mut('Gefahr oder Zugang entdeckt? Lange auf die Karte drücken oder hier beginnen.'),
      if (_fehler != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_fehler!)),
      if (_fotos.isNotEmpty) ...[
        _titel('Ins Kataster übernehmen'),
        const Mut('Eigene Fotos aus Einsätzen der letzten 24 Stunden. Antippen schlägt die Stelle vor.'),
        Padding(
            padding: const EdgeInsets.only(top: 6),
            child: SizedBox(
                height: 78,
                child: ListView.separated(
                    key: const Key('kataster-fotos'),
                    scrollDirection: Axis.horizontal,
                    itemCount: math.min(_fotos.length, 30),
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (c, n) => Semantics(
                        button: true,
                        label: '${tr('Ins Kataster übernehmen')}, ${_tagText(_fotos[n]['aufnahme'])}',
                        excludeSemantics: true,
                        child: InkWell(onTap: () => _uebernehmen(_fotos[n]), child: SizedBox(width: 104, child: ClipRRect(borderRadius: BorderRadius.circular(6), child: _einsatzbild(s, _fotos[n])))))))),
      ],
      if (_liste.isNotEmpty) ...[
        _titel('Meine Vorschläge'),
        for (final v in zeigen)
          Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(js(v['name']), style: const TextStyle(fontWeight: FontWeight.w600)),
                  Mut('${tr(stellenart(v['gruppe'], v['art']))}, ${_tagText(v['vorgeschlagen'])}', size: 12),
                  if (js(v['grund']).isNotEmpty) Mut('${tr('Grund')}: ${js(v['grund'])}', size: 12),
                ])),
                const SizedBox(width: 8),
                Chip2(vorschlagszustaende[v['zustand']] ?? js(v['zustand']),
                    color: switch (v['zustand']) { 'Freigegeben' => const Color(0xFF1B7F3B), 'Abgelehnt' => const Color(0xFFC62828), _ => const Color(0xFF475569) }, fg: Colors.white),
              ])),
        if (_liste.length > zeigen.length) Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: () => setState(() => _alle = true), child: const Text('Alle anzeigen'))),
      ],
    ]);
  }
}
