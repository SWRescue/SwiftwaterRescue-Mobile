// «Meine Rundgänge» der Rekognoszierung (SWRescue/SwiftwaterRescue#403, nur neuer Server, nicht im Demo): Karte im Menü, Liste und der
// Rundgang selbst mit den Stellen in der Reihenfolge des Servers. Zu jeder Stelle das letzte Foto zum Vergleich und ein Ergebnis.
// Kontrollieren können nur Eingeteilte. Ohne Netz gilt der letzte Stand, Ergebnisse warten auf dem Gerät (rundgang_ablage.dart).
// Die Entfernung rechnet nur diese Anzeige; der Standort geht nicht an den Server.
// MCard (ctx.dart) zeigt «buttons» unter «children»; die Reihenfolge der Argumente folgt der Anzeige.
// ignore_for_file: sort_child_properties_last
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/material.dart' as m show Text;
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';

import '../ausgang.dart' show voruebergehend;
import '../i18n.dart';
import 'ctx.dart';
import 'fahrten.dart' show fehlerText, hinweis;
import 'gefahrenkataster.dart' show stellenHochwasser;
import 'gefahrenkataster_fotos.dart';
import 'gefahrenkataster_regeln.dart';
import 'rundgang_ablage.dart';
import 'schichten.dart' show AlarmSchliesst;
import 'store.dart';
import 'swept.dart' show swKm;
import 'util.dart';

const _titel = 'Meine Rundgänge';
const _ergebnisse = {'Unveraendert': 'Unverändert', 'Veraendert': 'Verändert', 'NichtMehrDa': 'Nicht mehr da', 'NichtErreichbar': 'Stelle nicht erreichbar'};
const _staende = {'Geplant': 'geplant', 'Begonnen': 'begonnen', 'Erledigt': 'erledigt'};

/// Ältere Messwerte heissen nicht mehr «jetzt»; gleiche Grenze wie auf dem Server
const _messwertGueltig = Duration(hours: 3);

/// So viele Rundgänge stehen auf der Karte im Menü.
const _hoechstens = 3;

String _z2(int n) => n.toString().padLeft(2, '0');
String _datum(DateTime d) => '${_z2(d.day)}.${_z2(d.month)}.${d.year}';
String _wann(DateTime d) => '${_datum(d)}, ${_z2(d.hour)}:${_z2(d.minute)}';
DateTime? _zeit(Object? iso) => DateTime.tryParse(js(iso))?.toLocal();
String _zeitText(Object? iso) => switch (_zeit(iso)) { null => '', final d => _wann(d) };
String _abfluss(num q) => q.toStringAsFixed(q < 10 ? 1 : 0);

/// Vorlage übersetzen und füllen; die Werte sind Inhalte und bleiben, wie sie sind
String _fuellen(String vorlage, List<Object> werte) {
  var t = tr(vorlage);
  for (final (n, w) in werte.indexed) {
    t = t.replaceAll('{$n}', '$w');
  }
  return t;
}

bool rundgangOffen(J r) => js(r['stand']) != 'Erledigt';

void _oeffnen(BuildContext c, IncStore s, J r) => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => RundgangSeite(s: s, id: js(r['id']))));

/// Eintrag in Karte und Liste; der Name ist Inhalt der Organisation und wird nicht übersetzt
class _Eintrag extends StatelessWidget {
  const _Eintrag(this.s, this.r);
  final IncStore s;
  final J r;
  @override
  Widget build(BuildContext context) => ListTile(
      key: ValueKey('rundgang-${r['id']}'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      title: m.Text(js(r['name']), style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: m.Text([
        _zeitText(r['beginn']),
        _fuellen('{0} von {1} kontrolliert', [ji(r['erledigt']) ?? 0, (r['stellen'] as List? ?? const []).length]),
      ].where((x) => x.isNotEmpty).join(' · ')),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        Chip2(_staende[r['stand']] ?? js(r['stand']), color: rundgangOffen(r) ? null : okGreen),
        const Icon(Icons.chevron_right),
      ]),
      onTap: () => _oeffnen(context, s, r));
}

/// Karte im Menü ohne Einsatz; ohne offenen Rundgang steht hier nichts
class RundgaengeKarte extends StatefulWidget {
  const RundgaengeKarte({super.key, required this.s, this.speicher});
  final IncStore s;
  final Rundgangspeicher? speicher;
  @override
  State<RundgaengeKarte> createState() => _RundgaengeKarteState();
}

class _RundgaengeKarteState extends State<RundgaengeKarte> {
  IncStore get s => widget.s;
  late final Rundgangspeicher _sp = widget.speicher ?? Rundgangspeicher.fuer(s.acc.id);
  bool get _an => s.api.neu && !s.demo && s.funktion('org.gefahrenkataster');
  late final bool _hoert = _an; // der Umfang kann sich ändern, solange die Karte offen ist

  @override
  void initState() {
    super.initState();
    if (!_hoert) return;
    _sp.stand.addListener(_neu);
    unawaited(_laden());
  }

  @override
  void dispose() {
    if (_hoert) _sp.stand.removeListener(_neu);
    super.dispose();
  }

  void _neu() => mounted ? setState(() {}) : null;

  Future<void> _laden() async {
    await _sp.laden();
    _neu();
    try {
      await _sp.listeHolen(s.api);
    } catch (_) {} // kein Netz: es bleibt beim letzten Stand
  }

  @override
  Widget build(BuildContext context) {
    final offen = _an ? _sp.rundgaenge.where(rundgangOffen).toList() : const <J>[];
    return offen.isEmpty
        ? const SizedBox.shrink()
        : MCard(title: '${tr(_titel)} (${offen.length})', children: [
            for (final r in offen.take(_hoechstens)) _Eintrag(s, r),
          ], buttons: [
            OutlinedButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RundgaengeSeite(s: s, speicher: widget.speicher))),
                child: const Text('Alle Rundgänge')),
          ]);
  }
}

/// Eigene Rundgänge: offene und in den letzten 30 Tagen erledigte
class RundgaengeSeite extends StatefulWidget {
  const RundgaengeSeite({super.key, required this.s, this.speicher});
  final IncStore s;
  final Rundgangspeicher? speicher;
  @override
  State<RundgaengeSeite> createState() => _RundgaengeSeiteState();
}

class _RundgaengeSeiteState extends State<RundgaengeSeite> with AlarmSchliesst {
  @override
  IncStore get store => widget.s;
  late final Rundgangspeicher _sp = widget.speicher ?? Rundgangspeicher.fuer(store.acc.id);
  bool _da = false;
  String? _err;

  @override
  void initState() {
    super.initState();
    _sp.stand.addListener(_neu);
    unawaited(_laden());
  }

  @override
  void dispose() {
    _sp.stand.removeListener(_neu);
    super.dispose();
  }

  void _neu() => mounted ? setState(() {}) : null;

  Future<void> _laden() async {
    String? err;
    try {
      await _sp.listeHolen(store.api);
    } catch (e) {
      err = fehlerText(e);
    }
    if (mounted) setState(() => (_da = true, _err = err));
  }

  @override
  Widget build(BuildContext context) {
    final l = _sp.rundgaenge;
    return Scaffold(
        appBar: AppBar(title: const Text(_titel)),
        body: SafeArea(
            child: RefreshIndicator(
                onRefresh: _laden,
                child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
                  if (_err != null) ...[
                    Text(_err!, style: const TextStyle(color: accRed)),
                    Align(alignment: Alignment.centerLeft, child: smallBtn('Erneut versuchen', _laden)),
                  ],
                  if (!_da && l.isEmpty) const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator())),
                  if (_da && l.isEmpty && _err == null) const Mut('Du bist zurzeit auf keinem Rundgang eingeteilt.'),
                  for (final r in l) Card(margin: const EdgeInsets.symmetric(vertical: 5), child: _Eintrag(store, r)),
                ]))));
  }
}

/// Ein Rundgang: Übersicht oder eine Stelle davon
class RundgangSeite extends StatefulWidget {
  const RundgangSeite({super.key, required this.s, required this.id, this.speicher, this.fotoHolen});
  final IncStore s;
  final String id;
  final Rundgangspeicher? speicher;

  /// Foto holen und aufbereiten, null = abgebrochen; in Tests ersetzt
  final Future<Katasterfoto?> Function(ImageSource quelle)? fotoHolen;
  @override
  State<RundgangSeite> createState() => _RundgangSeiteState();
}

class _RundgangSeiteState extends State<RundgangSeite> with AlarmSchliesst {
  @override
  IncStore get store => widget.s;
  late final Rundgangspeicher _sp = widget.speicher ?? Rundgangspeicher.fuer(store.acc.id);
  final _rollen = ScrollController();
  final _text = TextEditingController();
  final _bilder = <String, Future<Uint8List?>>{};
  final _ohneBild = <String>{}; // nicht geladen; das nächste Laden versucht es erneut
  String? _stelleId; // null = Übersicht
  bool _nochmals = false, _liest = false, _sendet = false, _ohneNetz = false;
  String? _err, _fehler;
  int _lauf = 0, _wartend = 0;

  String get id => widget.id;
  J? get _d => _sp.detail(id);
  List<J> get _stellen => jl(_d?['stellen']);
  bool get _eingeteilt => jb(_d?['eingeteilt']);
  Kontrollentwurf _entwurf(J x) => _sp.entwurf(id, js(x['id']));

  @override
  void initState() {
    super.initState();
    _sp.stand.addListener(_standNeu);
    store.addListener(_ort);
    unawaited(_start());
  }

  @override
  void dispose() {
    _sp.stand.removeListener(_standNeu);
    store.removeListener(_ort);
    _rollen.dispose();
    _text.dispose();
    super.dispose();
  }

  LatLng? _zuletztOrt;

  /// Nur der eigene Standort zählt hier, nicht jeder neue Stand der Karte
  void _ort() {
    final p = store.selfAt;
    if (mounted && p != _zuletztOrt) setState(() => _zuletztOrt = p);
  }

  Future<void> _start() async {
    await _sp.laden();
    _wartend = _sp.wartend(id).length;
    if (mounted) setState(() {});
    await _laden();
    unawaited(_sp.nachsenden(store.api));
  }

  /// Nachgesendet: Der Server kennt die Ergebnisse jetzt
  void _standNeu() {
    if (!mounted) return;
    final n = _sp.wartend(id).length, weniger = n < _wartend;
    setState(() => _wartend = n);
    if (weniger) unawaited(_laden());
  }

  Future<void> _laden() async {
    final lauf = ++_lauf;
    String? err;
    var ohneNetz = false;
    try {
      await _sp.detailHolen(store.api, id);
    } catch (e) {
      ohneNetz = voruebergehend(e) && _d != null;
      if (!ohneNetz) err = fehlerText(e);
    }
    if (!mounted || lauf != _lauf) return;
    _bilder.removeWhere((f, _) => _ohneBild.contains(f));
    _ohneBild.clear();
    setState(() => (_err = err, _ohneNetz = ohneNetz));
    if (_eingeteilt) unawaited(_bilderLaden());
  }

  /// Vergleichsfotos vorab laden: Am Wasser fehlt oft das Netz
  Future<void> _bilderLaden() async {
    for (final x in _stellen) {
      if (!mounted) return;
      await _bild(x);
    }
    await _sp.bilderAufraeumen();
  }

  Future<Uint8List?>? _bild(J x) {
    final foto = js(jm(x['letztesFoto'])['id']);
    if (foto.isEmpty) return null;
    return _bilder[foto] ??= _sp.bild(store, js(x['id']), foto).then<Uint8List?>((b) => b, onError: (_) {
      _ohneBild.add(foto);
      return null;
    });
  }

  String? _ergebnis(J x) => (_sp.wartend(id)[js(x['id'])]?['ergebnis'] ?? jm(x['kontrolle'])['ergebnis']) as String?;
  bool _wartet(J x) => _sp.wartend(id).containsKey(js(x['id']));
  List<J> get _offen => _stellen.where((x) => _ergebnis(x) == null).toList();

  void _zeigen(String? stelle) {
    setState(() {
      _stelleId = stelle;
      _nochmals = false;
      _fehler = null;
      _text.text = stelle == null ? '' : _sp.entwuerfe['$id:$stelle']?.bemerkung ?? '';
    });
    if (_rollen.hasClients) _rollen.jumpTo(0);
  }

  Future<Katasterfoto?> _holen(ImageSource quelle) async {
    final f = await ImagePicker().pickImage(source: quelle, maxWidth: 1600, maxHeight: 1600, imageQuality: 90);
    if (f == null) return null;
    final b = await compute(katasterfotoAufbereiten, await f.readAsBytes());
    if (b == null) throw const FormatException();
    // Ohne Aufnahmezeit im Bild gilt jetzt
    final jetzt = DateTime.now(), zeit = b.aufnahme;
    return (bild: b.bild, vorschau: b.vorschau, aufnahme: zeit == null || zeit.isAfter(jetzt) ? jetzt : zeit);
  }

  Future<void> _foto(ImageSource quelle, Kontrollentwurf e) async {
    if (_liest || e.fotos.length >= kontrolleFotos) return;
    setState(() => _liest = true);
    try {
      final b = await (widget.fotoHolen ?? _holen)(quelle);
      if (b != null) e.fotos = [...e.fotos, b]; // auch wenn ein Alarm die Seite inzwischen schloss
    } on FormatException {
      if (mounted) hinweis(context, 'Nur JPEG-Fotos sind möglich.', fehler: true);
    } catch (_) {
      if (mounted) hinweis(context, 'Kein Zugriff auf Kamera oder Fotos.', fehler: true);
    } finally {
      if (mounted) setState(() => _liest = false);
    }
  }

  Future<void> _speichern(J x, Kontrollentwurf e) async {
    if (_sendet || _liest || !e.bereit) return;
    setState(() => (_sendet = true, _fehler = null));
    try {
      await _sp.erfassen(store.api, id, js(x['id']), e, skew: store.wtSkew);
      if (!mounted) return;
      _zeigen(_naechste(x));
    } catch (f) {
      if (mounted) setState(() => _fehler = fehlerText(f));
    } finally {
      if (mounted) setState(() => _sendet = false);
    }
  }

  /// Nächste offene Stelle flussabwärts, sonst eine übersprungene
  String? _naechste(J x) {
    final l = _stellen, ab = l.indexWhere((y) => y['id'] == x['id']), offen = _offen.where((y) => y['id'] != x['id']);
    return (offen.where((y) => l.indexWhere((z) => z['id'] == y['id']) > ab).firstOrNull ?? offen.firstOrNull)?['id'] as String?;
  }

  // ---------- Bausteine ----------

  Widget _abstand(Widget w) => Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: w);

  Widget _warnung(List<Widget> inhalt, {Key? key, Color farbe = accRed}) => Container(
      key: key,
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: farbe.withValues(alpha: .15), borderRadius: BorderRadius.circular(8), border: Border(left: BorderSide(color: farbe, width: 5))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: inhalt));

  Widget _sicherheit() => _warnung(key: const Key('sicherheit'), farbe: accOrange, const [Text('Nur vom Ufer aus beurteilen und nie allein.', style: TextStyle(fontWeight: FontWeight.bold))]);

  Widget _hauptknopf(Key key, String text, VoidCallback? tun) => _abstand(FilledButton(
      key: key, style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)), onPressed: tun, child: Text(text, style: const TextStyle(fontSize: 17))));

  List<Widget> _meldungen() => [
        if (_err != null) ...[
          Text(_err!, style: const TextStyle(color: accRed)),
          Align(alignment: Alignment.centerLeft, child: smallBtn('Erneut versuchen', _laden)),
        ],
        if (_sp.abgelehnt)
          _warnung(key: const Key('abgelehnt'), [
            const Text('Ein nachgesendetes Ergebnis hat der Server abgelehnt, zum Beispiel weil der Rundgang gelöscht wurde. Melde es der Verwaltung.'),
            Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: () => setState(() => _sp.abgelehnt = false), child: const Text('Verstanden'))),
          ]),
        if (_sp.ungesichert)
          _warnung(key: const Key('ungesichert'), const [
            Text('Der Speicher des Geräts ist voll. Lass die App offen, bis das Netz zurück ist, sonst gehen Ergebnisse verloren.'),
          ]),
        // Ob seither ein Hochwasser kam, kann das Gerät ohne Netz nicht wissen
        if (_ohneNetz)
          _warnung(key: const Key('ohne-netz'), farbe: accOrange, [
            Text(_fuellen('Keine Verbindung. Stand vom {0}: Ein Hochwasser seither ist hier nicht zu sehen.', [_wann(_sp.detailZeit(id)!)])),
          ]),
      ];

  // ---------- Übersicht ----------

  List<Widget> _uebersicht(J d) {
    final r = jm(d['rundgang']), offen = _offen, hoch = offen.where((x) => jb(x['ueberSchwelle'])).toList(), stellen = _stellen;
    return [
      m.Text(js(r['name']), style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
      const SizedBox(height: 4),
      m.Text([_zeitText(r['beginn']), jl(r['personen']).map((p) => js(p['name'])).join(', ')].where((x) => x.isNotEmpty).join(' · ')),
      if (js(r['bemerkung']).isNotEmpty) _abstand(m.Text(js(r['bemerkung']))),
      if (_wartend > 0) _abstand(Mut(_fuellen('Ergebnisse, die auf das Netz warten: {0}', [_wartend]))),
      if (offen.isEmpty && stellen.isNotEmpty)
        _warnung(key: const Key('alle-fertig'), farbe: okGreen, const [Text('Alle Stellen sind kontrolliert. Danke!')])
      else ...[
        if (hoch.isNotEmpty)
          _warnung(key: const Key('start-hochwasser'), [
            const Text('Hochwasser: Diese Stellen jetzt nicht aufsuchen:', style: TextStyle(fontWeight: FontWeight.bold)),
            m.Text(hoch.map((x) => js(x['name'])).join(', ')),
          ]),
        _sicherheit(),
        if (_eingeteilt) ...[
          _hauptknopf(const Key('beginnen'), offen.length == stellen.length ? 'Kontrolle beginnen' : 'Kontrolle fortsetzen', offen.isEmpty ? null : () => _zeigen(js(offen.first['id']))),
          const Mut('Öffne den Rundgang vor dem Aufbruch einmal mit Netz. Danach geht die Kontrolle auch ohne.'),
        ] else
          const Mut('Kontrollieren können nur die Eingeteilten.'),
      ],
      const SizedBox(height: 8),
      for (final (n, x) in stellen.indexed)
        Card(
            margin: const EdgeInsets.symmetric(vertical: 4),
            child: ListTile(
                key: ValueKey('stelle-${x['id']}'),
                leading: m.Text('${n + 1}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                title: m.Text(js(x['name']), style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(stellenart(x['gruppe'], x['art'])),
                  if (_ergebnis(x) != null || _wartet(x)) _chips(x),
                ]),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _zeigen(js(x['id'])))),
    ];
  }

  Widget _chips(J x) => Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Wrap(spacing: 6, runSpacing: 4, children: [
        if (_ergebnis(x) case final e?) Chip2(_ergebnisse[e] ?? e, color: e == 'Unveraendert' ? okGreen : null),
        if (_wartet(x)) const Chip2('wartet auf das Netz', color: accOrange),
      ]));

  // ---------- Stelle ----------

  String _angaben(J x) {
    final p = store.selfAt, la = jd(x['breite']), lo = jd(x['laenge']), q = jd(x['abfluss']), zeit = _zeit(x['abflussZeit']);
    return [
      tr(stellenart(x['gruppe'], x['art'])),
      if (stellenufer[x['ufer']] case final u?) tr(u),
      if (p != null && la != null && lo != null) _fuellen('Entfernung {0}', [swKm(geoDist(p, LatLng(la, lo)))]),
      if (q != null && zeit != null)
        DateTime.now().difference(zeit) <= _messwertGueltig ? _fuellen('Abfluss jetzt {0} m³/s', [_abfluss(q)]) : _fuellen('Abfluss {0} m³/s am {1}', [_abfluss(q), _wann(zeit)]),
    ].join(' · ');
  }

  Widget _vergleich(J x) {
    final f = jm(x['letztesFoto']);
    if (js(f['id']).isEmpty) return _abstand(const Mut('Von dieser Stelle gibt es noch kein Foto.'));
    return _abstand(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FutureBuilder<Uint8List?>(
          key: ValueKey('bild-${f['id']}'),
          future: _bild(x),
          builder: (c, r) => r.data != null
              ? ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 360),
                      child: Image.memory(r.data!, key: const Key('letztes-foto'), fit: BoxFit.contain, gaplessPlayback: true, errorBuilder: (_, _, _) => const Icon(Icons.broken_image))))
              : r.connectionState == ConnectionState.done
                  ? const Icon(Icons.image_not_supported_outlined)
                  : const SizedBox(height: 120, child: Center(child: CircularProgressIndicator()))),
      Mut(['${tr('Letztes Foto')}, ${_zeit(f['aufnahme']) == null ? '' : _datum(_zeit(f['aufnahme'])!)}', if (jd(f['abfluss']) case final q?) '${_abfluss(q)} m³/s'].join(' · ')),
    ]));
  }

  Widget _vorhanden(J x) {
    final k = jm(x['kontrolle']);
    return MCard(key: const Key('vorhanden'), title: 'Ergebnis', children: [
      _chips(x),
      if (!_wartet(x)) ...[
        const SizedBox(height: 4),
        m.Text([_zeitText(k['zeit']), js(k['von'])].where((t) => t.isNotEmpty).join(' · ')),
        if (js(k['bemerkung']).isNotEmpty) m.Text(js(k['bemerkung'])),
      ],
    ], buttons: [
      if (_eingeteilt) OutlinedButton(onPressed: () => setState(() => _nochmals = true), child: const Text('Nochmals kontrollieren')),
    ]);
  }

  List<Widget> _formular(J x) {
    final e = _entwurf(x), fest = _sendet || _liest;
    return [
      _abstand(const Text('Wie ist die Stelle?', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold))),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final MapEntry(:key, :value) in _ergebnisse.entries)
          ChoiceChip(
              key: ValueKey('ergebnis-$key'),
              label: Text(value, style: const TextStyle(fontSize: 16)),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
              selected: e.ergebnis == key,
              onSelected: _sendet ? null : (_) => setState(() => e.ergebnis = key)),
      ]),
      const SizedBox(height: 6),
      _abstand(TextField(
          key: const Key('bemerkung'),
          controller: _text,
          enabled: !_sendet,
          maxLength: 500,
          minLines: 3,
          maxLines: 6,
          style: const TextStyle(fontSize: 16),
          decoration: InputDecoration(
              labelText: trn(switch (e.ergebnis) { 'Veraendert' => 'Was ist anders?', 'NichtErreichbar' => 'Weshalb nicht erreichbar?', _ => 'Bemerkung (freiwillig)' }),
              border: const OutlineInputBorder(),
              alignLabelWithHint: true),
          onChanged: (t) => setState(() => e.bemerkung = t))),
      if (e.fotos.isNotEmpty)
        _abstand(Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (n, f) in e.fotos.indexed)
            Stack(children: [
              ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Image.memory(f.vorschau, width: 120, height: 90, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox(width: 120, height: 90))),
              Positioned(
                  right: 0,
                  child: IconButton.filled(
                      visualDensity: VisualDensity.compact,
                      tooltip: trn('Foto entfernen'),
                      onPressed: fest ? null : () => setState(() => e.fotos = [...e.fotos]..removeAt(n)),
                      icon: const Icon(Icons.close))),
            ]),
        ])),
      const Text('Foto vom gleichen Ort'),
      _abstand(Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        for (final (quelle, icon, text) in const [(ImageSource.camera, Icons.photo_camera, 'Foto aufnehmen'), (ImageSource.gallery, Icons.photo_library, 'Aus der Galerie')])
          OutlinedButton.icon(onPressed: fest || e.fotos.length >= kontrolleFotos ? null : () => _foto(quelle, e), icon: Icon(icon), label: Text(text)),
        if (_liest) const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
      ])),
      const Mut('Höchstens 3 Fotos, auf denen niemand erkennbar ist. Die Verwaltung prüft sie vor der Freigabe.'),
      if (_fehler != null) _abstand(Text(_fehler!, style: TextStyle(color: Theme.of(context).colorScheme.error, fontWeight: FontWeight.w600))),
      _hauptknopf(const Key('speichern'), _sendet ? 'Wird gesendet …' : 'Speichern und weiter', e.bereit && !fest ? () => _speichern(x, e) : null),
    ];
  }

  List<Widget> _stelle(J x) {
    final n = _stellen.indexWhere((y) => y['id'] == x['id']) + 1, seit = stellenHochwasser(x);
    return [
      Mut(_fuellen('Stelle {0} von {1}', [n, _stellen.length])),
      m.Text(js(x['name']), style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
      const SizedBox(height: 4),
      m.Text(_angaben(x), key: const Key('angaben')),
      if (jb(x['ueberSchwelle'])) _warnung(key: const Key('stelle-hochwasser'), const [Text('Hier herrscht Hochwasser. Jetzt nicht ans Wasser, die Kontrolle verschieben.')]),
      _sicherheit(),
      if (seit.isNotEmpty) _abstand(m.Text(seit)),
      if (js(x['beschreibung']).isNotEmpty) _abstand(m.Text(js(x['beschreibung']))),
      _vergleich(x),
      if (_ergebnis(x) != null && !_nochmals) _vorhanden(x) else if (_eingeteilt) ..._formular(x) else const Mut('Kontrollieren können nur die Eingeteilten.'),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final d = _d, x = _stelleId == null ? null : _stellen.where((y) => y['id'] == _stelleId).firstOrNull;
    return PopScope(
        canPop: x == null,
        onPopInvokedWithResult: (did, _) {
          if (!did && !_sendet) _zeigen(null);
        },
        child: Scaffold(
            appBar: AppBar(title: const Text('Rundgang')),
            body: SafeArea(
                child: RefreshIndicator(
                    onRefresh: _laden,
                    child: ListView(controller: _rollen, padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
                      ..._meldungen(),
                      if (d == null && _err == null) const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator())),
                      if (d != null) ...x == null ? _uebersicht(d) : _stelle(x),
                    ])))));
  }
}
