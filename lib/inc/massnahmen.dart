// «Meine Massnahmen» (nur neuer Server, nicht im Demo): wofür jemand selbst zuständig ist, mit Rückmeldung: erledigt (mit Fotos), zur Prüfung
// geben, mehr Zeit, nicht übernehmen. Was möglich ist, sagt der Server. Woher eine Massnahme stammt, bleibt auf die Art beschränkt.
// Routen massnahmen und massnahmen/rueckmelden der Brücke (Form der neuen API).
// MCard (ctx.dart) zeigt «buttons» unter «children»; die Reihenfolge der Argumente folgt der Anzeige.
// ignore_for_file: sort_child_properties_last
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/material.dart' as m show Text;
import 'package:image_picker/image_picker.dart';

import '../api.dart' show ApiError;
import '../i18n.dart';
import '../monitor.dart' show massnahmeStand;
import 'ctx.dart';
import 'fahrten.dart' show fehlerText, hinweis;
import 'schaden.dart' show istJpeg;
import 'schichten.dart' show AlarmSchliesst;
import 'store.dart';
import 'util.dart';

const _titel = 'Meine Massnahmen';

/// Höchstens so viele Fotos je Massnahme (wie der Server)
const massnahmeFotos = 5;

/// So viele Titel stehen auf der Karte im Menü.
const _hoechstens = 3;

const _herkunft = {'review': 'Aus einem Review', 'sicherheitsmeldung': 'Aus einer Sicherheitsmeldung', 'sitzung': 'Aus einer Sitzung', 'frei': 'Direkt erfasst'};

enum _Art { erledigt, zeit, zurueck }

String _z2(int n) => n.toString().padLeft(2, '0');
String _datum(DateTime d) => '${_z2(d.day)}.${_z2(d.month)}.${d.year}';
String _tag(Object? iso) => switch (DateTime.tryParse(js(iso))) { null => '', final d => _datum(d) };
String _isoTag(DateTime d) => '${d.year}-${_z2(d.month)}-${_z2(d.day)}';

/// Wartet sie auf die Bestätigung, ist für die zuständige Person nichts mehr zu tun.
bool massnahmeOffen(J x) => js(x['stand']) != 'bestaetigen';

/// Ein älterer Server kennt keine Massnahmen: wie keine
Future<J> _abfragen(IncStore s) async {
  try {
    return await s.api.call('massnahmen');
  } on ApiError catch (e) {
    if (e.status == 404 || e.status == 501) return {'massnahmen': const <J>[]};
    rethrow;
  }
}

class _Frist extends StatelessWidget {
  const _Frist(this.x);
  final J x;
  @override
  Widget build(BuildContext context) => Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
        if (_tag(x['frist']) case final t when t.isNotEmpty) Mut(tr('Frist: {0}').replaceAll('{0}', t)),
        if (js(x['stand']) == 'ueberfaellig') const Chip2('Überfällig', color: accRed),
        if (!massnahmeOffen(x)) const Chip2('Zu bestätigen', color: okGreen),
      ]);
}

/// Karte im Menü ohne Einsatz; ohne offene Massnahmen steht hier nichts
class MassnahmenKarte extends StatefulWidget {
  const MassnahmenKarte({super.key, required this.s});
  final IncStore s;
  @override
  State<MassnahmenKarte> createState() => _MassnahmenKarteState();
}

class _MassnahmenKarteState extends State<MassnahmenKarte> {
  IncStore get s => widget.s;
  List<J> _offen = const [];

  @override
  void initState() {
    super.initState();
    massnahmeStand.addListener(_laden);
    unawaited(_laden());
  }

  @override
  void dispose() {
    massnahmeStand.removeListener(_laden);
    super.dispose();
  }

  Future<void> _laden() async {
    if (!s.api.neu || s.demo || !s.funktion('org.massnahmen')) return;
    try {
      final l = jl((await _abfragen(s))['massnahmen']).where(massnahmeOffen).toList();
      if (mounted) setState(() => _offen = l);
    } catch (_) {} // kein Netz: es bleibt beim letzten Stand
  }

  @override
  Widget build(BuildContext context) => _offen.isEmpty || !s.funktion('org.massnahmen')
      ? const SizedBox.shrink()
      : MCard(title: '${tr(_titel)} (${_offen.length})', children: [
          for (final x in _offen.take(_hoechstens))
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  // Titel ist Inhalt der Organisation und wird nicht übersetzt
                  m.Text(js(x['titel']), style: const TextStyle(fontWeight: FontWeight.w600)),
                  _Frist(x),
                ])),
        ], buttons: [
          OutlinedButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => MassnahmenSeite(s: s))), child: const Text('Ansehen und melden')),
        ]);
}

/// Liste der eigenen Massnahmen; auch nach dem Antippen des Hinweises
class MassnahmenSeite extends StatefulWidget {
  const MassnahmenSeite({super.key, required this.s});
  final IncStore s;

  /// Einsatz-App, deren Seite offen ist: nach einem weiteren Hinweis nur neu laden
  static IncStore? offen;
  @override
  State<MassnahmenSeite> createState() => _MassnahmenSeiteState();
}

class _MassnahmenSeiteState extends State<MassnahmenSeite> with AlarmSchliesst {
  @override
  IncStore get store => widget.s;
  List<J>? _liste;
  String? _err;
  int _lauf = 0; // nur die neuste Antwort zählt

  @override
  void initState() {
    super.initState();
    MassnahmenSeite.offen = store;
    massnahmeStand.addListener(_laden);
    unawaited(_laden());
  }

  @override
  void dispose() {
    if (identical(MassnahmenSeite.offen, store)) MassnahmenSeite.offen = null;
    massnahmeStand.removeListener(_laden);
    super.dispose();
  }

  Future<void> _laden() async {
    final lauf = ++_lauf;
    try {
      final l = jl((await _abfragen(store))['massnahmen']);
      if (mounted && lauf == _lauf) setState(() => (_liste = l, _err = null));
    } catch (e) {
      if (mounted && lauf == _lauf) setState(() => _err = fehlerText(e));
    }
  }

  Widget _eintrag(J x) => Card(
      margin: const EdgeInsets.symmetric(vertical: 5),
      child: ListTile(
          key: ValueKey('massnahme-${x['id']}'),
          title: m.Text(js(x['titel']), style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Padding(padding: const EdgeInsets.only(top: 4), child: _Frist(x)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => MassnahmeSeite(s: store, x: x)))));

  @override
  Widget build(BuildContext context) {
    final l = _liste;
    return Scaffold(
        appBar: AppBar(title: const Text(_titel)),
        body: SafeArea(
            child: RefreshIndicator(
                onRefresh: _laden,
                child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
                  if (_err != null) ...[
                    Text(_err!, style: const TextStyle(color: accRed)),
                    Align(alignment: Alignment.centerLeft, child: smallBtn('Erneut versuchen', _laden)),
                  ] else if (l == null)
                    const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator())),
                  if (l != null) ...[
                    if (l.isEmpty) const Mut('Du bist zurzeit für keine Massnahme zuständig.') else const Mut('Dafür bist du zuständig. Den Bericht dahinter siehst du hier nicht.'),
                    for (final x in l) _eintrag(x),
                  ],
                ]))));
  }
}

/// Was ein Alarm nicht verlieren darf: Er schliesst die Seite mitten in der Eingabe.
class _Merker {
  const _Merker(this.id, this.art, this.text, this.frist, this.fotos);
  final String id, text;
  final _Art art;
  final DateTime? frist;
  final List<Uint8List> fotos;
}

/// Eine Massnahme mit der Rückmeldung dazu
class MassnahmeSeite extends StatefulWidget {
  const MassnahmeSeite({super.key, required this.s, required this.x, this.fotoWaehlen});
  final IncStore s;
  final J x;

  /// Foto holen, null = abgebrochen; in Tests ersetzt
  final Future<Uint8List?> Function(ImageSource quelle)? fotoWaehlen;
  @override
  State<MassnahmeSeite> createState() => _MassnahmeSeiteState();
}

class _MassnahmeSeiteState extends State<MassnahmeSeite> with AlarmSchliesst {
  /// Nur im Arbeitsspeicher und nur nach einem Alarm
  static final _gemerkt = Expando<_Merker>();

  @override
  IncStore get store => widget.s;
  J get x => widget.x;
  final _text = TextEditingController();
  List<Uint8List> _fotos = [];
  _Art _art = _Art.erledigt;
  DateTime? _frist;
  bool _laeuft = false;
  String? _fehler;

  @override
  void initState() {
    super.initState();
    if (_gemerkt[store] case final g? when g.id == js(x['id'])) {
      _gemerkt[store] = null;
      _art = g.art;
      _text.text = g.text;
      _frist = g.frist;
      _fotos = g.fotos;
    }
  }

  @override
  void dispose() {
    if (store.alarm != null && (_text.text.trim().isNotEmpty || _fotos.isNotEmpty)) _gemerkt[store] = _Merker(js(x['id']), _art, _text.text, _frist, _fotos);
    _text.dispose();
    super.dispose();
  }

  bool get _bereit => !_laeuft && _text.text.trim().isNotEmpty && (_art != _Art.zeit || _frist != null);

  void _waehlen(_Art a) => setState(() {
        _art = a;
        _text.clear();
        _frist = null;
        _fehler = null;
      });

  static Future<Uint8List?> _aufnehmen(ImageSource quelle) async =>
      (await ImagePicker().pickImage(source: quelle, maxWidth: 1600, maxHeight: 1600, imageQuality: 80, requestFullMetadata: false))?.readAsBytes();

  Future<void> _foto(ImageSource quelle) async {
    try {
      final b = await (widget.fotoWaehlen ?? _aufnehmen)(quelle);
      if (b == null || !mounted) return;
      if (!istJpeg(b)) return hinweis(context, 'Nur JPEG-Fotos sind möglich.', fehler: true);
      setState(() => _fotos = [..._fotos, b]);
    } catch (_) {
      if (mounted) hinweis(context, 'Kein Zugriff auf Kamera oder Fotos.', fehler: true);
    }
  }

  Future<void> _fristWaehlen() async {
    final jetzt = DateTime.now(), bisher = DateTime.tryParse(js(x['frist'])) ?? jetzt;
    final ab = DateUtils.addDaysToDate(DateUtils.dateOnly(bisher.isAfter(jetzt) ? bisher : jetzt), 1);
    final d = await showDatePicker(context: context, initialDate: _frist ?? ab, firstDate: ab, lastDate: DateTime(ab.year + 3, ab.month, ab.day));
    if (d != null && mounted) setState(() => _frist = d);
  }

  /// art: erledigt, pruefung, zeit oder zurueck
  Future<void> _senden(String art, String fertig) async {
    if (!_bereit) return;
    setState(() => (_laeuft = true, _fehler = null));
    try {
      await store.api.call('massnahmen/rueckmelden',
          body: {
            'id': x['id'],
            'art': art,
            'text': _text.text.trim(),
            'frist': _art == _Art.zeit ? _isoTag(_frist!) : null,
            'belege': [
              if (_art == _Art.erledigt)
                for (final (i, f) in _fotos.indexed) {'name': 'Foto ${i + 1}.jpg', 'daten': base64Encode(f)},
            ],
          },
          timeout: const Duration(seconds: 60)); // Fotos über ein schwaches Netz
      massnahmeStand.value++;
      if (!mounted) {
        _gemerkt[store] = null; // ein Alarm schloss die Seite während des Sendens; angekommen ist es trotzdem
        return;
      }
      hinweis(context, fertig);
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() => _fehler = fehlerText(e));
      if (e is ApiError && !e.offline) massnahmeStand.value++; // z. B. inzwischen jemand anderem zugeteilt: Die Liste zeigt den neuen Stand
    } finally {
      if (mounted) setState(() => _laeuft = false);
    }
  }

  Widget _textfeld(String label) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: TextField(
          key: const ValueKey('text'),
          controller: _text,
          maxLength: 2000,
          minLines: 4,
          maxLines: 8,
          enabled: !_laeuft,
          style: const TextStyle(fontSize: 16),
          decoration: InputDecoration(labelText: trn(label), counterText: '', border: const OutlineInputBorder(), isDense: true, alignLabelWithHint: true),
          onChanged: (_) => setState(() {})));

  List<Widget> _belege() => [
        if (_fotos.isNotEmpty)
          Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Wrap(spacing: 8, runSpacing: 8, children: [
                for (final f in _fotos)
                  Stack(children: [
                    ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: Image.memory(f, width: 100, height: 100, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox(width: 100, height: 100))),
                    Positioned(
                        right: 0,
                        child: IconButton.filled(
                            visualDensity: VisualDensity.compact,
                            tooltip: trn('Entfernen'),
                            onPressed: _laeuft ? null : () => setState(() => _fotos = [for (final y in _fotos) if (!identical(y, f)) y]),
                            icon: const Icon(Icons.close))),
                  ]),
              ])),
        Wrap(spacing: 8, runSpacing: 6, children: [
          for (final (quelle, icon, text) in const [(ImageSource.camera, Icons.photo_camera, 'Foto aufnehmen'), (ImageSource.gallery, Icons.photo_library, 'Aus der Galerie')])
            OutlinedButton.icon(onPressed: _laeuft || _fotos.length >= massnahmeFotos ? null : () => _foto(quelle), icon: Icon(icon), label: Text(text)),
        ]),
        const Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Mut('Fotos sind freiwillig, höchstens fünf. Ein PDF fügst du in der Web-App an.')),
      ];

  Widget _knopf(String text, VoidCallback? tun, {bool haupt = false}) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: haupt ? FilledButton(onPressed: tun, child: Text(text)) : OutlinedButton(onPressed: tun, child: Text(text)));

  /// Der Server sagt, ob sofort abgeschlossen werden darf und ob jemand anders prüfen kann.
  List<Widget> _erledigt() {
    final ab = jb(x['darfAbschliessen']), pruefen = jb(x['darfZurPruefung']);
    return [
      _textfeld('Was wurde gemacht?'),
      ..._belege(),
      if (ab) _knopf('Als erledigt melden', _bereit ? () => _senden('erledigt', 'Danke, als erledigt gemeldet.') : null, haupt: true),
      if (pruefen) _knopf('Zur Prüfung geben', _bereit ? () => _senden('pruefung', 'Danke, zur Prüfung gegeben.') : null, haupt: !ab),
      Padding(
          padding: const EdgeInsets.only(top: 6),
          child: ab && pruefen
              ? const Mut('«Als erledigt melden» schliesst sie sofort ab. Nach «Zur Prüfung geben» schaut jemand anders sie an und schliesst sie ab.')
              : pruefen
                  ? const Mut('Danach bestätigt eine zweite Person.')
                  : null),
      const Divider(height: 28),
      _knopf('Ich brauche mehr Zeit', _laeuft ? null : () => _waehlen(_Art.zeit)),
      _knopf('Ich kann das nicht übernehmen', _laeuft ? null : () => _waehlen(_Art.zurueck)),
    ];
  }

  List<Widget> _zeit() => [
        Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
                onPressed: _laeuft ? null : _fristWaehlen,
                icon: const Icon(Icons.event),
                label: Text(_frist == null ? 'Neue Frist wählen' : tr('Neue Frist: {0}').replaceAll('{0}', _datum(_frist!))))),
        const Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Mut('Bis die neue Frist angenommen ist, gilt die bisherige.')),
        _textfeld('Warum?'),
        _knopf('Neue Frist vorschlagen', _bereit ? () => _senden('zeit', 'Neue Frist vorgeschlagen') : null, haupt: true),
        _knopf('Abbrechen', _laeuft ? null : () => _waehlen(_Art.erledigt)),
      ];

  List<Widget> _zurueck() => [
        const Mut('Die Massnahme bleibt offen. Wer Review oder Meldung bearbeitet, sucht jemand anderen.'),
        _textfeld('Warum?'),
        _knopf('Massnahme zurückgeben', _bereit ? () => _senden('zurueck', 'Massnahme zurückgegeben') : null, haupt: true),
        _knopf('Abbrechen', _laeuft ? null : () => _waehlen(_Art.erledigt)),
      ];

  @override
  Widget build(BuildContext context) {
    final beschreibung = js(x['beschreibung']), grund = js(x['begruendung']), wunsch = _tag(x['fristvorschlag']), antwort = js(x['rueckmeldung']);
    final t = Theme.of(context);
    return Scaffold(
        appBar: AppBar(title: const Text('Massnahme')),
        body: SafeArea(
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
          // Titel, Beschreibung, Begründung und Rückmeldung sind Inhalte der Organisation und werden nicht übersetzt
          MCard(children: [
            m.Text(js(x['titel']), style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            _Frist(x),
            if (_herkunft[js(x['herkunft'])] case final h?) Mut(h),
            if (beschreibung.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: m.Text(beschreibung)),
          ]),
          if (grund.isNotEmpty && massnahmeOffen(x)) MCard(title: 'Noch nicht erledigt', children: [m.Text(grund)]),
          if (!massnahmeOffen(x))
            MCard(title: 'Erledigt gemeldet', children: [
              if (antwort.isNotEmpty) m.Text(antwort),
              const Mut('Jetzt bestätigt eine zweite Person.'),
            ])
          else
            MCard(title: switch (_art) { _Art.erledigt => null, _Art.zeit => 'Neue Frist vorschlagen', _Art.zurueck => 'Massnahme zurückgeben' }, children: [
              if (wunsch.isNotEmpty && _art == _Art.erledigt) Mut(tr('Du hast eine neue Frist vorgeschlagen: {0}').replaceAll('{0}', wunsch)),
              ...switch (_art) { _Art.erledigt => _erledigt(), _Art.zeit => _zeit(), _Art.zurueck => _zurueck() },
              if (_fehler != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_fehler!, style: TextStyle(color: t.colorScheme.error))),
            ]),
        ])));
  }
}
