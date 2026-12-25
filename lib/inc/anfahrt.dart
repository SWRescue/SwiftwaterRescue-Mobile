// Ansicht «Anfahrt» der nativen Einsatz-App: alles Relevante auf dem Weg zum Einsatz, von oben nach unten nach Wichtigkeit.
// «Ich fahre»: Gefahr, Auftrag und Ziel gross, der Rest auf Tippen, Antworten nur mit einem Knopf oder mit der Stimme.
// «Ich fahre mit»: alles offen, mit Tastatur und Karte. Bei halber Höhe (geteilter Bildschirm) eine kompakte Form.
// Zustand: store_anfahrt.dart, Regeln: anfahrt_regeln.dart, Sprache: ../sprache.dart.
import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import 'anfahrt_regeln.dart';
import 'ctx.dart';
import 'einsatzort_regeln.dart' show ortZeile;
import 'hydro.dart';
import 'material.dart' show matOn, matText;
import 'rd.dart' show kmT;
import 'sos.dart';
import 'status.dart';
import 'store.dart';
import 'tasks.dart';
import 'uebergabe.dart' show fueVon;
import 'util.dart';
import 'voice.dart' show vxDur;
import '../i18n.dart';
import '../note_aktion.dart' show verstandenText;
import '../sprache.dart';
import '../zustellung.dart';

const anfBlockName = {
  'gefahr': 'Gefahr',
  'auftrag': 'Mein Auftrag',
  'ziel': 'Mein Ziel',
  'lage': 'Lage in Kürze',
  'nachrichten': 'Nachrichten und Funk',
  'kraefte': 'Kräfte',
  'vorbereiten': 'Vorbereiten',
};
const anfRegelName = {'halterung': 'Nur mit Handy in der Halterung', 'stand': 'Nur im Stand', 'vorlesen': 'Keine Bedienung, nur Vorlesen'};
const anfLandName = {'CH': 'Schweiz', 'DE': 'Deutschland', 'AT': 'Österreich', 'IT': 'Italien', 'FR': 'Frankreich'};

/// Unter dieser Höhe gilt die kompakte Form (Navi im Fenster daneben)
const anfKompaktH = 520.0;

const _gross = {'gefahr', 'auftrag', 'ziel'};

/// «Rechtliches»: Hinweis für Fahrende, geltende Regel und amtliche Texte
Future<void> anfRechtliches(BuildContext c, IncStore s) => showDialog<void>(
    context: c,
    builder: (d) => AlertDialog(
            title: const Text('Rechtliches'),
            scrollable: true,
            content: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              Text(s.anfHinweisText),
              const SizedBox(height: 8),
              const Text('Zum Bedienen anhalten und parkieren. Ein Halt an der Ampel gilt nicht überall als Stand.'),
              const SizedBox(height: 8),
              Mkv([
                (tr('Land'), tr(anfLandName[s.anfLandJetzt] ?? s.anfLandJetzt)),
                (tr('Am Steuer'), tr(anfRegelName[s.anfRegel] ?? '')),
              ]),
              if (s.anfNurNavi) const Mut('Während der Fahrt zeigt das Handy in diesem Land nur die Navigation. Neues wird vorgelesen.'),
              const SizedBox(height: 8),
              const Text('Der Notruf und das Quittieren einer Gefahr sind nie gesperrt.'),
              const SizedBox(height: 12),
              const Mut('Das ist keine Rechtsauskunft. Amtliche Texte:'),
              for (final l in jl(s.anf?['laender']))
                for (final v in jl(l['links']))
                  Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                          onPressed: () => launchUrl(Uri.parse(js(v['url'])), mode: LaunchMode.externalApplication).catchError((_) => false),
                          child: Text('${tr(anfLandName[l['land']] ?? js(l['land']))}: ${js(v['t'])}'))),
            ]),
            actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Schliessen'))]));

enum _Stimme { hoert, liest, zaehlt }

class AnfahrtAnsicht extends StatefulWidget {
  const AnfahrtAnsicht({super.key, required this.s, required this.map});
  final IncStore s;
  final MapCtl map;
  @override
  State<AnfahrtAnsicht> createState() => _AnfahrtAnsichtState();
}

class _AnfahrtAnsichtState extends State<AnfahrtAnsicht> {
  IncStore get s => widget.s;
  MapCtl get map => widget.map;

  final _auf = <String>{}; // «Ich fahre»: aufgeklappte Blöcke
  final _txt = TextEditingController();
  Timer? _takt;
  bool _verspaetung = false, _busy = false, _stimmeDa = false, _alleAuftraege = false;
  int? _letzter; // zuletzt beantworteter Auftrag: Ein nachgesprochener Grund bezieht sich darauf
  List<String>? _mitbringen;
  int _mitbringenUm = 0;

  // Spracheingabe
  _Stimme? _stimme;
  String _gesagt = '';
  int _rest = 0, _lauf = 0;

  @override
  void initState() {
    super.initState();
    _takt = Timer.periodic(const Duration(seconds: 2), (_) => mounted ? setState(() {}) : null); // Tempo und Uhrzeiten
    _stimmePruefen();
  }

  @override
  void dispose() {
    _takt?.cancel();
    _txt.dispose();
    if (_stimme != null) {
      _lauf++;
      SprachEingabe.i.abbrechen();
    }
    super.dispose();
  }

  Future<void> _stimmePruefen() async {
    final da = await SprachEingabe.i.moeglich(js(s.anf?['sprache']));
    if (mounted && da != _stimmeDa) setState(() => _stimmeDa = da);
  }

  // ---------- Aktionen ----------
  Future<void> _tun(Future<void> Function() f) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await f();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _navi(double lat, double lon, String name) => navGo(s, lat, lon, name, melden: false, daneben: s.geteiltDa && s.anfGeteilt);

  Future<void> _uebernehmen(J a, {bool navi = false}) => _tun(() async {
        _letzter = ji(a['id']);
        if (!await s.anfUebernehmen(a) || !navi) return;
        final z = taskZiel(s, a);
        if (z != null) await _navi(z.p.latitude, z.p.longitude, z.name);
      });

  Future<void> _kannNicht(J a) async {
    _letzter = ji(a['id']);
    if (!s.anfSelbst) return taskBack(context, s, a);
    await _tun(() => s.anfKannNicht(a));
  }

  Future<void> _erledigt(J a) async {
    _letzter = ji(a['id']);
    if (!s.anfSelbst) return taskDone(context, s, a);
    await _tun(() => s.anfErledigt(a));
  }

  /// Sprechen, vorlesen, nach 5 Sekunden senden
  Future<void> _sprechen() async {
    final n = ++_lauf, bezug = _letzter ?? _auftraege.map((a) => ji(a['id'])).firstOrNull;
    await Vorleser.i.stopp();
    if (!mounted) return;
    setState(() {
      _stimme = _Stimme.hoert;
      _gesagt = '';
    });
    final t = await SprachEingabe.i.hoeren(js(s.anf?['sprache']), teil: (x) {
      if (mounted && n == _lauf) setState(() => _gesagt = x);
    });
    if (!mounted || n != _lauf) return;
    if (t == null) {
      setState(() => _stimme = null);
      s.toast('Nichts verstanden. Nochmals sprechen oder über Funk melden.', 'info');
      return _stimmePruefen();
    }
    setState(() {
      _gesagt = t;
      _stimme = _Stimme.liest;
    });
    await Vorleser.i.lies(t);
    for (var i = 5; i > 0; i--) {
      if (!mounted || n != _lauf) return;
      setState(() {
        _stimme = _Stimme.zaehlt;
        _rest = i;
      });
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    if (!mounted || n != _lauf) return;
    setState(() => _stimme = null);
    if (await s.anfNachricht(t, auftrag: bezug, gesprochen: true)) _letzter = null;
  }

  void _stimmeAbbrechen() {
    _lauf++;
    SprachEingabe.i.abbrechen();
    Vorleser.i.stopp();
    setState(() => _stimme = null);
  }

  Future<void> _senden() async {
    final t = _txt.text.trim();
    if (t.isEmpty) return;
    await _tun(() async {
      if (await s.anfNachricht(t)) _txt.clear();
    });
  }

  Future<void> _mitbringenLaden() async {
    final t = DateTime.now().millisecondsSinceEpoch;
    if (!matOn(s) || t - _mitbringenUm < 120000) return;
    _mitbringenUm = t;
    try {
      final d = await s.api.call('material/incident');
      if (mounted) setState(() => _mitbringen = [for (final x in jl(d['mitbringen'])) matText(x)]);
    } catch (_) {} // ohne das Modul oder ohne Netz fehlt der Eintrag
  }

  // ---------- Daten ----------
  /// Eigene laufende Aufträge: übernommene voran, dann offene; was jemand anders übernommen hat, zuletzt
  List<J> get _auftraege {
    int r(J a) => a['st'] == 'open' ? 1 : (ji(jm(a['taken_by'])['id']) == s.uid ? 0 : 2);
    return s.tasks.where((a) => jb(a['mine']) && taskRuns(a)).toList()
      ..sort((a, b) => r(a) != r(b) ? r(a) - r(b) : (ji(a['nr']) ?? 0) - (ji(b['nr']) ?? 0));
  }

  ({LatLng? p, String name, num? eta})? get _ziel {
    final x = stOf(s, s.uid), t = x?['tgt'] is Map ? jm(x!['tgt']) : null;
    if (t != null) return (p: llOf(t), name: js(t['name']), eta: jn(x!['eta']));
    final a = _auftraege.where((a) => a['st'] == 'taken').firstOrNull, z = a == null ? null : taskZiel(s, a);
    if (z != null) return (p: z.p, name: z.name, eta: jn(x?['eta']));
    if (llOf(s.ort) case final o?) return (p: o, name: 'Einsatzort', eta: jn(x?['eta']));
    final i = llOf(s.inc);
    return i == null ? null : (p: i, name: '{LS}', eta: jn(x?['eta']));
  }

  // ---------- Bausteine ----------
  Widget _knopf(String t, VoidCallback? f, {bool stark = false, Color? farbe, bool kompakt = false, bool frei = false}) {
    final an = frei || s.anfGesperrt == AnfSperre.keine ? (_busy ? null : f) : null;
    final st = ButtonStyle(
        minimumSize: WidgetStatePropertyAll(Size(64, s.anfSelbst ? (kompakt ? 50 : 60) : 44)),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 14)),
        textStyle: WidgetStatePropertyAll(TextStyle(fontSize: s.anfSelbst ? (kompakt ? 16 : 18) : 15, fontWeight: FontWeight.bold)),
        backgroundColor: farbe == null || an == null ? null : WidgetStatePropertyAll(farbe),
        foregroundColor: farbe == null || an == null ? null : WidgetStatePropertyAll(fgOn(farbe)));
    return stark || farbe != null ? FilledButton(onPressed: an, style: st, child: Text(t, textAlign: TextAlign.center)) : OutlinedButton(onPressed: an, style: st, child: Text(t, textAlign: TextAlign.center));
  }

  Widget _reihe(List<Widget> l) => Padding(padding: const EdgeInsets.only(top: 8), child: Wrap(spacing: 8, runSpacing: 8, children: l));

  double get _fs => s.anfSelbst ? 20 : 16;

  Widget _karte(String k, List<Widget> l, {Color? farbe, String kurz = '', required bool kompakt}) {
    final t = Theme.of(context), falten = s.anfSelbst && !_gross.contains(k), offen = !falten || _auf.contains(k);
    return Card(
        margin: const EdgeInsets.symmetric(vertical: 4),
        color: farbe,
        child: Padding(
            padding: EdgeInsets.all(kompakt ? 10 : 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              InkWell(
                  onTap: !falten || s.anfGesperrt != AnfSperre.keine ? null : () => setState(() => offen ? _auf.remove(k) : _auf.add(k)),
                  child: Row(children: [
                    Expanded(
                        child: Text(anfBlockName[k]!,
                            style: t.textTheme.labelLarge?.copyWith(color: farbe != null ? fgOn(farbe) : t.colorScheme.onSurfaceVariant, fontWeight: FontWeight.bold, fontSize: falten ? 17 : null))),
                    if (falten && !offen && kurz.isNotEmpty) Flexible(child: Text(kurz, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    if (falten) Icon(offen ? Icons.expand_less : Icons.expand_more, size: 28),
                  ])),
              if (offen) ...l,
            ])));
  }

  // ---------- Blöcke ----------
  List<Widget> _gefahr(bool kompakt) => [
        for (final g in s.gefahrenOffen)
          Card(
              margin: const EdgeInsets.symmetric(vertical: 4),
              color: sosRed,
              child: Padding(
                  padding: EdgeInsets.all(kompakt ? 10 : 14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text('${g.zeichen} ${g.titel}', style: TextStyle(color: Colors.white, fontSize: _fs + 1, fontWeight: FontWeight.w900)),
                    if (g.text.isNotEmpty) Text(g.text, style: TextStyle(color: Colors.white, fontSize: _fs - 3)),
                    const SizedBox(height: 8),
                    // Quittieren einer Gefahr ist nie gesperrt
                    _knopf('Verstanden', () => s.gefahrVerstanden(g), farbe: Colors.white, kompakt: kompakt, frei: true),
                  ]))),
      ];

  Widget _auftrag(bool kompakt) {
    final l = _auftraege, zeige = _alleAuftraege || !s.anfSelbst ? l : l.take(1).toList();
    return _karte(
        'auftrag',
        [
          if (l.isEmpty) const Mut('Noch kein Auftrag.'),
          for (final (n, a) in zeige.indexed) ...[if (n > 0) const Divider(height: 24), ..._auftragZeilen(a, kompakt)],
          if (l.length > zeige.length) _reihe([_knopf('Weitere Aufträge: ${l.length - 1}', () => setState(() => _alleAuftraege = true), kompakt: kompakt)]),
        ],
        kompakt: kompakt);
  }

  List<Widget> _auftragZeilen(J a, bool kompakt) {
    s.gesehen(zuAuftrag, ji(a['id']));
    final offen = a['st'] == 'open', meiner = ji(jm(a['taken_by'])['id']) == s.uid, ziel = taskZiel(s, a), bis = jn(a['ready']);
    final col = hexColor(a['color'], hexColor(taskColor)), ort = taskPlaceTxt(s, a), treff = a['meet'] is Map ? js(jm(a['meet'])['name']) : '';
    final kannNicht = !s.anfSelbst || s.anfKnopf('kann_nicht');
    return [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 4), child: Chip2(js(a['code']), color: col)),
        const SizedBox(width: 8),
        Expanded(child: Text(js(a['title']), style: TextStyle(fontSize: kompakt ? _fs - 1 : _fs + 2, fontWeight: FontWeight.bold))),
      ]),
      if (bis != null) Text('Bereit bis ${taskReadyTxt(bis, DateTime.now())}', style: TextStyle(fontSize: _fs, fontWeight: FontWeight.bold)),
      if (!kompakt && js(a['note']).isNotEmpty) Text(js(a['note']), maxLines: 6, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: _fs - 2)),
      if (!kompakt && ort.isNotEmpty) Text(ort, style: TextStyle(fontSize: _fs - 3)),
      if (!kompakt && treff.isNotEmpty) Text('${tr('Treffpunkt')}: $treff', style: TextStyle(fontSize: _fs - 3)),
      if (!offen && !meiner) Text('${tr('übernommen von')} ${js(jm(a['taken_by'])['name'])}', style: TextStyle(fontSize: _fs - 3)),
      _reihe([
        if (offen && ziel != null && s.feat('nav')) _knopf('Übernehmen und navigieren', () => _uebernehmen(a, navi: true), farbe: okGreen, kompakt: kompakt),
        if (offen) _knopf('Auftrag übernehmen', () => _uebernehmen(a), stark: ziel == null, kompakt: kompakt),
        if (meiner && !offen && (!s.anfSelbst || s.anfKnopf('erledigt'))) _knopf('Erledigt', () => _erledigt(a), farbe: okGreen, kompakt: kompakt),
        if ((offen || meiner) && kannNicht) _knopf('Kann nicht', () => _kannNicht(a), kompakt: kompakt),
      ]),
    ];
  }

  Widget _naviKnopf(({LatLng? p, String name, num? eta}) z, bool kompakt) =>
      _knopf('🧭 ${tr('Navigieren')}', () => _navi(z.p!.latitude, z.p!.longitude, z.name), farbe: const Color(0xFF2563EB), kompakt: kompakt, frei: true);

  Widget _zielBlock(bool kompakt) {
    final z = _ziel, me = s.selfAt;
    final frist = [for (final a in _auftraege) if (a['st'] == 'taken' && ji(jm(a['taken_by'])['id']) == s.uid) ?jn(a['ready'])].firstOrNull;
    final d = z?.p == null || me == null ? null : geoDist(me, z!.p!), jetzt = DateTime.now().millisecondsSinceEpoch / 1000 + s.wtSkew;
    final res = anfReserve(z?.eta, frist), spaet = res != null && res < 0;
    final min = z?.eta == null ? null : ((z!.eta! - jetzt) / 60).round();
    final minuten = [for (final m in (s.anf?['minuten'] as List? ?? const [5, 10, 20])) ?ji(m)];
    return _karte(
        'ziel',
        [
          if (z == null)
            const Mut('Noch kein Ziel.')
          else ...[
            Text(z.name, style: TextStyle(fontSize: _fs, fontWeight: FontWeight.bold)),
            Text(
                [
                  if (min != null) '${tr('Ankunft')} ${fmtHM(z.eta)} (${min <= 0 ? tr('jetzt') : '$min min'})',
                  if (d != null) '${kmT(d)} ${tr('Luftlinie')}',
                ].join(' · '),
                style: TextStyle(fontSize: _fs)),
            if (frist != null)
              Text(
                  res == null
                      ? 'Bereit bis ${taskReadyTxt(frist, DateTime.now())}'
                      : '${tr('Bereit bis ${taskReadyTxt(frist, DateTime.now())}')} · ${tr(spaet ? '${-res} min zu spät' : '$res min Reserve')}',
                  style: TextStyle(fontSize: _fs, fontWeight: FontWeight.bold, color: spaet ? accRed : null)),
          ],
          if (_verspaetung)
            _reihe([
              for (final m in minuten)
                _knopf('+$m min', () {
                  setState(() => _verspaetung = false);
                  _tun(() => s.anfVerspaetung(m));
                }, stark: true, kompakt: kompakt),
            ])
          else
            _reihe([
              if (z?.p != null && s.feat('nav')) _naviKnopf(z!, kompakt),
              if (stOn(s) && (!s.anfSelbst || s.anfKnopf('verspaetet')) && minuten.isNotEmpty) _knopf('Ich verspäte mich', () => setState(() => _verspaetung = true), kompakt: kompakt),
            ]),
        ],
        kompakt: kompakt);
  }

  Widget _lage(bool kompakt) {
    final i = s.inc!, seit = jn(s.myPart?['joined_at']), vermisst = s.rescuees.where((r) => s.resSt(r) == 'miss').toList();
    final pls = s.plsList().where((p) => p.at != null).toList()..sort((a, b) => b.at!.compareTo(a.at!));
    final wasser = {for (final h in s.hyInc) js(h['water'])}.where((x) => x.isNotEmpty).join(', ');
    int neu(Iterable<J> l) => seit == null ? 0 : l.where((x) => (jn(x['created']) ?? 0) > seit).length;
    final nMsg = neu(s.msgs.where((m) => ji(m['from_user']) != s.uid && s.msgForMe(m))), nPoi = neu(s.pois.where((p) => ji(p['created_by']) != s.uid));
    return _karte(
        'lage',
        [
          Mkv([
            (tr('Einsatztyp'), tr(s.kindOf(i).name)),
            (tr('Meldung'), js(i['message'])),
            (tr('Einsatzort'), ortZeile(s.ort, s.csys)),
            (tr('Gewässer'), wasser),
            (tr('Vermisst'), vermisst.isEmpty ? '' : vermisst.map((r) => js(r['name'])).join(', ')),
            if (pls.isNotEmpty) (tr('Letzte Sichtung'), '${fmtHM(pls.first.at)} (${tr(agoS(s.now, pls.first.at!))})'),
            (tr('Seit dem Annehmen neu'), [if (nMsg > 0) tr('Nachrichten: $nMsg'), if (nPoi > 0) tr('Markierungen: $nPoi')].join(', ')),
          ]),
          if (!s.anfSelbst || !s.anfFaehrt) _reihe([_knopf('Karte öffnen', () => s.anfZurKarte(true), kompakt: kompakt)]),
        ],
        kurz: vermisst.isEmpty ? '' : '${tr('Vermisst')}: ${vermisst.length}',
        kompakt: kompakt);
  }

  Widget _nachrichten(bool kompakt) {
    final l = s.msgs.where((m) => ji(m['from_user']) != s.uid && s.msgForMe(m)).toList()..sort((a, b) => (jn(a['created']) ?? 0).compareTo(jn(b['created']) ?? 0));
    final m = l.lastOrNull, offen = !s.anfSelbst || _auf.contains('nachrichten'), funk = s.vx.on ? s.vx.list(null).lastOrNull : null;
    if (m != null && offen) s.gesehen(zuNachricht, ji(m['id']));
    return _karte(
        'nachrichten',
        [
          if (m == null) const Mut('Noch keine Nachrichten.'),
          if (m != null) ...[
            Mut('${js(m['from_name'])} · ${fmtHM(jn(m['created']))}'),
            Text(js(m['text']), style: TextStyle(fontSize: _fs)),
            _reihe([
              _knopf('Vorlesen', () => s.anfLies('${tr('Nachricht von ${js(m['from_name'])}')}. ${js(m['text'])}', bezug: (zuNachricht, ji(m['id'])!)), kompakt: kompakt),
              if (s.anfDarfSchreiben && (!s.anfSelbst || s.anfKnopf('verstanden')))
                _knopf('Verstanden', () => _tun(() => s.anfNachricht(verstandenText(js(m['text'])))), kompakt: kompakt),
            ]),
          ],
          if (funk != null) ...[
            const Divider(height: 24),
            Mut('${tr('Durchsage')} «${s.vx.chName(ji(funk['ch']))}» · ${js(funk['name'])} · ${vxDur(jn(funk['dur']))}'),
            _reihe([_knopf('Abspielen', () => s.vx.play(ji(funk['id'])!), kompakt: kompakt)]),
          ],
          if (!s.anfSelbst && s.anfDarfSchreiben) ...[
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                  child: TextField(
                      controller: _txt,
                      maxLength: 500,
                      minLines: 1,
                      maxLines: 4,
                      decoration: InputDecoration(labelText: trn('Nachricht an die Einsatzleitung'), counterText: '', isDense: true))),
              IconButton(tooltip: trn('Senden'), icon: const Icon(Icons.send), onPressed: _busy ? null : _senden),
            ]),
          ],
        ],
        kurz: m == null ? '' : js(m['from_name']),
        kompakt: kompakt);
  }

  Widget _kraefte(bool kompakt) {
    final l = s.participants.where((p) => p['left_at'] == null && p['mode'] != 'declined').toList(), fue = ji(fueVon(s)?['id']);
    final leitung = l.where((p) => fue != null ? ji(p['user_id']) == fue : s.leadMode(js(p['mode']))).toList(); // wer führt (SWRescue/SwiftwaterRescue#217), sonst nach der Einrückoption
    final anruf = leitung.map((p) => telBtn(s, p)).whereType<Widget>().firstOrNull;
    final weg = l.where((p) => anfUnterwegs.contains(stSysU(s, p['user_id']))).toList()
      ..sort((a, b) => (jn(stOf(s, a['user_id'])?['eta']) ?? double.infinity).compareTo(jn(stOf(s, b['user_id'])?['eta']) ?? double.infinity));
    return _karte(
        'kraefte',
        [
          if (stOn(s)) Text(stSum(s), style: TextStyle(fontSize: _fs - 2)) else Text('Dabei: ${l.length}'),
          if (leitung.isNotEmpty) Mkv([(tr('Einsatzleitung'), leitung.map((p) => js(p['name'])).join(', '))]),
          for (final p in weg.take(s.anfSelbst ? 3 : 12)) Mut('${js(p['name'])}: ${stTxt(s, stOf(s, p['user_id']))}'),
          if (anruf != null) _reihe([Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Mut('Einsatzleitung', size: 12), s.anfGesperrt == AnfSperre.keine ? anruf : IgnorePointer(child: Opacity(opacity: .4, child: anruf))])]),
        ],
        kompakt: kompakt);
  }

  Widget? _vorbereiten(bool kompakt) {
    unawaited(_mitbringenLaden());
    final treff = [for (final a in _auftraege) if (a['meet'] is Map && js(jm(a['meet'])['name']).isNotEmpty) js(jm(a['meet'])['name'])];
    final hy = s.feat('hydro') ? s.hyIds.take(2).toList() : const <String>[], m = _mitbringen ?? const [];
    if (treff.isEmpty && hy.isEmpty && m.isEmpty) return null;
    return _karte(
        'vorbereiten',
        [
          Mkv([
            (tr('Bitte mitbringen'), m.join('\n')),
            (tr('Treffpunkt'), treff.join(', ')),
            for (final id in hy) (hyName(s.hyStation(id) ?? {'name': id}), hyNow(s, id)),
          ]),
        ],
        kompakt: kompakt);
  }

  // ---------- Kopf, Frage und Fuss ----------
  Widget _stufeKnopf(String k, String t) => Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
          label: Text(t),
          showCheckmark: false,
          labelPadding: EdgeInsets.zero,
          selected: (s.anfStufe ?? 'selbst') == k,
          // zur strengeren Stufe jederzeit, zu «Ich fahre mit» nur im Stand
          onSelected: k == 'mitfahrt' && s.anfFaehrt ? null : (_) => s.anfStufeSetzen(k)));

  Widget _kopf(bool kompakt) => Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 0),
      child: Row(children: [
        Expanded(
            child: s.anfStufe == null || kompakt
                ? Text('Anfahrt', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold))
                : SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [_stufeKnopf('selbst', '🚗 ${tr('Ich fahre')}'), _stufeKnopf('mitfahrt', '👥 ${tr('Ich fahre mit')}')]))),
        if (s.anfSelbst)
          IconButton(tooltip: trn(s.anfTon ? 'Vorlesen ausschalten' : 'Vorlesen einschalten'), icon: Icon(s.anfTon ? Icons.volume_up : Icons.volume_off), onPressed: () => s.setAnfTon(!s.anfTon)),
        IconButton(tooltip: trn('Rechtliches'), icon: const Icon(Icons.gavel), onPressed: () => anfRechtliches(context, s)),
        IconButton(tooltip: trn('Ansicht «Anfahrt» schliessen'), icon: const Icon(Icons.close), onPressed: s.anfSchliessen),
      ]));

  Widget _frage(bool kompakt) => Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      color: Theme.of(context).colorScheme.secondaryContainer,
      child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Fährst du selbst?', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text(s.anfHinweisText),
            const SizedBox(height: 8),
            // Auch während der Fahrt: Nur so erreichen Mitfahrende ihre Ansicht
            Row(children: [
              Expanded(child: _knopf('🚗 ${tr('Ich fahre')}', () => s.anfStufeSetzen('selbst'), stark: true, kompakt: kompakt, frei: true)),
              const SizedBox(width: 8),
              Expanded(child: _knopf('👥 ${tr('Ich fahre mit')}', () => s.anfStufeSetzen('mitfahrt'), kompakt: kompakt, frei: true)),
            ]),
            const Mut('Ohne Antwort gilt «Ich fahre».', size: 12),
          ])));

  Widget _hinweis(String t, {Color farbe = accOrange}) => Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: farbe, borderRadius: BorderRadius.circular(12)),
      child: Text(t, style: TextStyle(color: fgOn(farbe), fontSize: s.anfSelbst ? 17 : 14, fontWeight: FontWeight.bold)));

  Widget _stimmeKarte(bool kompakt) => Material(
      color: Theme.of(context).colorScheme.primaryContainer,
      child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(
                switch (_stimme) {
                  _Stimme.hoert => 'Sprich jetzt …',
                  _Stimme.liest => 'Verstanden wurde:',
                  _ => 'Wird gesendet in $_rest s',
                },
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
            if (_gesagt.isNotEmpty)
              ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: kompakt ? 60 : 160),
                  child: SingleChildScrollView(reverse: true, child: Text('«$_gesagt»', style: const TextStyle(fontSize: 20)))),
            _reihe([
              // Abbrechen ist nie gesperrt: Es verhindert, dass etwas Falsches hinausgeht
              _knopf('Abbrechen', _stimmeAbbrechen, farbe: accRed, kompakt: kompakt, frei: true),
              if (_stimme == _Stimme.hoert) _knopf('Fertig', SprachEingabe.i.beenden, kompakt: kompakt) else _knopf('Nochmals sprechen', _sprechen, kompakt: kompakt),
            ]),
          ])));

  Widget? _fuss(bool kompakt) {
    if (_stimme != null) return _stimmeKarte(kompakt);
    final sprich = _stimmeDa && s.anfDarfSchreiben && s.anfGesperrt != AnfSperre.navigation, sos = sosMay(s);
    if (!sprich && !sos) return null;
    return Material(
        elevation: 6,
        child: Padding(
            padding: EdgeInsets.fromLTRB(12, kompakt ? 4 : 8, 12, kompakt ? 4 : 8),
            child: Row(children: [
              Expanded(child: sprich ? _knopf('🎤 ${tr('Antwort sprechen')}', _sprechen, stark: true, kompakt: kompakt) : const SizedBox.shrink()),
              if (sos) Padding(padding: const EdgeInsets.only(left: 12), child: SosButton(s: s)),
            ])));
  }

  Widget _inhalt(bool kompakt) {
    final sperre = s.anfGesperrt, z = _ziel;
    if (sperre == AnfSperre.navigation) {
      return ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
        if (s.anfStufe == null) _frage(kompakt),
        ..._gefahr(kompakt),
        _hinweis('Während der Fahrt zeigt das Handy in diesem Land nur die Navigation. Neues wird vorgelesen.'),
        const SizedBox(height: 12),
        if (z?.p != null && s.feat('nav')) _naviKnopf(z!, kompakt),
      ]);
    }
    return ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
      ..._gefahr(kompakt),
      if (s.anfStufe == null) _frage(kompakt),
      if (sperre == AnfSperre.stand) _hinweis('Zum Bedienen anhalten und parkieren. Neues wird vorgelesen.'),
      if (sperre == AnfSperre.vorlesen) _hinweis('Bis zur Ankunft ohne Bedienung. Neues wird vorgelesen.'),
      if (s.offline) _hinweis('Kein Netz: Antworten warten und gehen hinaus, sobald die Verbindung zurück ist.'),
      if (!s.offline && s.ausgangN > 0) _hinweis('Warten auf das Netz: ${s.ausgangN}'),
      for (final k in anfOrdnung(s.anf?['bloecke']).skip(1))
        ?switch (k) {
          'auftrag' => s.taskOn ? _auftrag(kompakt) : null,
          'ziel' => _zielBlock(kompakt),
          'lage' => _lage(kompakt),
          'nachrichten' => s.feat('msg') || s.vx.on ? _nachrichten(kompakt) : null,
          'kraefte' => _kraefte(kompakt),
          'vorbereiten' => _vorbereiten(kompakt),
          _ => null,
        },
    ]);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        if (s.inc == null || s.anf == null) return const SizedBox.shrink();
        return Material(
            color: Theme.of(context).colorScheme.surface,
            child: SafeArea(
                child: LayoutBuilder(builder: (context, b) {
              final kompakt = b.maxHeight < anfKompaktH;
              return Column(children: [_kopf(kompakt), Expanded(child: _inhalt(kompakt)), ?_fuss(kompakt)]);
            })));
      });
}
