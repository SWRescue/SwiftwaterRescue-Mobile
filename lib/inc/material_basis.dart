// Gemeinsames der Materialseiten: Zugang mit Rechten und Organisation, Kurzliste, Auflösen eines Tags oder QR-Codes, Leser für mehrere
// Tags nacheinander und die Zeile einer Liste.
import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';

import '../api.dart';
import '../i18n.dart';
import '../materiallink.dart';
import '../neu/ausbildungsmangel.dart' show trMit;
import '../neu/sitzung.dart';
import '../nfc.dart';
import '../sys.dart' show nfcEinstellungen;
import 'ctx.dart';
import 'mein_material.dart' show MatQrScannen;
import 'schichten.dart' show AlarmSchliesst;
import 'store.dart';
import 'util.dart';

const matBlau = Color(0xFF1D7FD1);

/// Konto, Organisation und Rechte für die Materialseiten. Die Rechte blenden nur aus, prüfen tut der Server.
class MatZugang {
  const MatZugang(this.api, {this.organisation, this.rechte = const {}, this.ausleihe = true, this.reservation = true, this.pruefung = true});
  factory MatZugang.von(IncStore s) =>
      MatZugang(s.api, organisation: NeuToken.aus(s.api.token)?.mandant, rechte: {for (final r in const ['mat', 'mat_out', 'mat_chk']) if (s.can(r)) r},
          ausleihe: s.funktion('material.ausleihe'), reservation: s.funktion('material.reservation'), pruefung: s.funktion('material.pruefung'));

  final Api api;
  final String? organisation;
  final Set<String> rechte;

  /// Für die ganze Organisation eingeschaltet
  final bool ausleihe, reservation, pruefung;

  bool get verwalten => rechte.contains('mat');
  bool get ausgeben => ausleihe && (verwalten || rechte.contains('mat_out'));
  bool get pruefen => pruefung && (verwalten || rechte.contains('mat_chk'));

  /// Inventur, Buchen am Lagerfach und Tags beschreiben: jedes der drei Rechte genügt
  bool get einRecht => rechte.isNotEmpty;

  bool eigen(MaterialLink l) => l.gehoertZu(api.base, organisation);
  MaterialLink? link(MatZiel z, String kennung) => organisation == null ? null : MaterialLink(normBase(api.base), organisation!, z, kennung);
}

void matHinweis(BuildContext c, String text, {bool fehler = false}) => ScaffoldMessenger.of(c)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text), backgroundColor: fehler ? accRed : null));

String matFehler(Object e) => e is ApiError ? e.message : tr('Unerwarteter Fehler');

/// Aufruf mit Hinweis bei Erfolg bzw. Fehler; null bei Fehler
Future<J?> matAufruf(BuildContext c, Api api, String route, {J? body, Map<String, String>? query, String? ok}) async {
  try {
    final r = await api.call(route, body: body, query: query);
    if (ok != null && c.mounted) matHinweis(c, tr(ok));
    return r;
  } catch (e) {
    if (c.mounted) matHinweis(c, matFehler(e), fehler: true);
    return null;
  }
}

/// Schliesst alle Materialseiten, sobald ein Alarm auf der Karte steht; damit endet auch das Lesen von Tags.
class MatAlarmschutz extends StatefulWidget {
  const MatAlarmschutz({super.key, required this.s, required this.child});
  final IncStore s;
  final Widget child;
  @override
  State<MatAlarmschutz> createState() => _MatAlarmschutzState();
}

class _MatAlarmschutzState extends State<MatAlarmschutz> with AlarmSchliesst {
  @override
  IncStore get store => widget.s;
  @override
  Widget build(BuildContext context) => widget.child;
}

List<J> matJ(Object? l) => [for (final x in l as List? ?? const []) if (x is Map) Map<String, dynamic>.from(x)];
int matN(Object? v) => ji(v) ?? 0;
String matS(Object? v) => v == null ? '' : '$v';

/// «Rettungsweste RW-03 (M)»
String matName(J g) => '${matS(g['artikel'])} ${matS(g['nummer'])}${matS(g['groesse']).isEmpty ? '' : ' (${matS(g['groesse'])})'}'.trim();

/// Kurzliste: alle Einzelstücke, Sets und Lagerorte, ohne Preise und Personen
class MatListe {
  MatListe(J j)
      : stuecke = matJ(j['gegenstaende']),
        orte = matJ(j['lagerorte']);
  final List<J> stuecke, orte;

  static Future<MatListe> laden(Api api) async => MatListe(await api.call('material/short'));

  /// Lagerorte mit eigenem Tag: Ein Set trägt ihn als Gegenstand
  List<J> get tagOrte => [for (final o in orte) if (o['art'] != 'set') o];
  J? stueck(String kennung) => stuecke.where((g) => g['kennung'] == kennung || g['id'] == kennung).firstOrNull;
  J? ort(String kennung) => orte.where((o) => o['kennung'] == kennung).firstOrNull;
  String ortName(Object? id) => matS(orte.where((o) => o['id'] == id).firstOrNull?['name']);

  /// Tag, QR-Code oder Inventar-Nr. auflösen; [MatFund.fehler] sagt, warum es nicht geht. Ein Tag muss zur Organisation gehören.
  MatFund finden(MatZugang z, String roh, {required bool tag}) {
    final l = materialLinkAus(roh), t = roh.trim();
    if (l != null) {
      if (tag && !z.eigen(l)) return const MatFund(fehler: 'Dieser Tag gehört zu einer anderen Organisation.');
      if (l.ziel == MatZiel.ort) {
        final o = ort(l.kennung);
        return o == null ? const MatFund(fehler: 'Diesen Lagerort gibt es nicht mehr.') : MatFund(ort: o);
      }
    }
    final k = l?.kennung ?? t, g = stueck(k) ?? (l != null ? null : stuecke.where((g) => matS(g['nummer']).toLowerCase() == t.toLowerCase()).firstOrNull);
    return g == null ? const MatFund(fehler: 'Dieses Material gibt es nicht.') : MatFund(stueck: g);
  }
}

class MatFund {
  const MatFund({this.stueck, this.ort, this.fehler});
  final J? stueck, ort;
  final String? fehler;
}

/// Lädt die Kurzliste für eine Seite: Fehler mit «Nochmals versuchen», sonst der Inhalt
class MatLaden extends StatelessWidget {
  const MatLaden({super.key, required this.daten, required this.fehler, required this.nochmals, required this.bauen});
  final Object? daten;
  final String? fehler;
  final VoidCallback nochmals;
  final List<Widget> Function() bauen;
  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
        if (fehler != null) ...[
          Text(fehler!, style: const TextStyle(color: accRed)),
          Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: nochmals, child: const Text('Nochmals versuchen'))),
        ],
        if (daten == null && fehler == null) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
        if (daten != null) ...bauen(),
      ]);
}

/// Zeile einer Liste: Zeichen, Name, Angaben und rechts ein Knopf
class MatZeile extends StatelessWidget {
  const MatZeile(this.zeichen, this.farbe, this.titel, this.text, {super.key, this.rechts, this.onTap});
  final IconData zeichen;
  final Color farbe;
  final String titel, text;
  final Widget? rechts;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Card(
      margin: const EdgeInsets.symmetric(vertical: 3),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
          onTap: onTap,
          child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              child: Row(children: [
                Icon(zeichen, color: farbe),
                const SizedBox(width: 10),
                Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(titel, style: const TextStyle(fontWeight: FontWeight.w600)),
                  if (text.isNotEmpty) Mut(text),
                ])),
                ?rechts,
                if (rechts == null && onTap != null) const Icon(Icons.chevron_right),
              ]))));
}

Widget matTitel(BuildContext c, String t) =>
    Padding(padding: const EdgeInsets.only(top: 14, bottom: 4), child: Text(t, style: Theme.of(c).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)));

/// Fortschritt mit Text darüber
Widget matFortschritt(String text, int ist, int von) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(text, style: const TextStyle(fontWeight: FontWeight.w600)),
      const SizedBox(height: 6),
      LinearProgressIndicator(value: von == 0 ? 0 : ist / von, minHeight: 8),
    ]));

/// Breiter Hauptknopf unten auf der Seite
Widget matHaupt(String text, VoidCallback? f, {Key? key}) => SafeArea(
    child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
        child: SizedBox(width: double.infinity, height: 50, child: FilledButton(key: key, onPressed: f, child: Text(text, style: const TextStyle(fontSize: 16))))));

/// Hört auf Tags, solange die Seite oben liegt. Android liest von selbst; iOS öffnet dafür ein eigenes Fenster, das nach etwa einer Minute
/// endet: «Weiter lesen» startet es neu, die Seite behält ihre Liste.
mixin MatNfc<T extends StatefulWidget> on State<T> {
  NfcStand? nfcStand;
  bool nfcLiest = false, nfcBegonnen = false;
  late final NfcHoerer _hoerer = NfcHoerer(tr(nfcHinweis), _tag, beendet: () {
    if (mounted) setState(() => nfcLiest = false);
  });
  late final AppLifecycleListener _leben = AppLifecycleListener(onResume: nfcPruefen);
  Future<void> _reihe = Future.value();

  /// Text im Fenster von iOS
  String get nfcHinweis;
  Future<void> nfcTag(NfcGriff t);

  @override
  void initState() {
    super.initState();
    _leben;
    nfcPruefen();
  }

  @override
  void dispose() {
    _leben.dispose();
    unawaited(NfcRunde.aus(_hoerer));
    super.dispose();
  }

  Future<void> nfcPruefen() async {
    final s = await Nfc.i.stand();
    if (!mounted) return;
    setState(() => nfcStand = s);
    if (s == NfcStand.an && !Nfc.i.fenster && !nfcLiest) await nfcStarten();
  }

  Future<void> nfcStarten() async {
    setState(() => (nfcLiest = true, nfcBegonnen = true));
    await NfcRunde.an(_hoerer);
  }

  Future<void> nfcStoppen() async {
    if (mounted) setState(() => nfcLiest = false);
    await NfcRunde.aus(_hoerer);
  }

  /// Der Reihe nach; steht ein Dialog oder eine andere Seite darüber, zählt der Tag nicht
  Future<void> _tag(NfcGriff t) => _reihe = _reihe.then((_) async {
        if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
        await nfcTag(t);
      }).catchError((Object _) {});
}

/// Leiste zum Erfassen: Tags nacheinander, QR-Code oder Inventar-Nr. [code] erhält die Adresse bzw. die Eingabe.
class MatLeser extends StatefulWidget {
  const MatLeser({super.key, required this.text, required this.code});
  final String text;
  final Future<void> Function(String roh, {required bool tag}) code;
  @override
  State<MatLeser> createState() => _MatLeserState();
}

class _MatLeserState extends State<MatLeser> with MatNfc {
  String _letzte = '';
  DateTime _zeit = DateTime(2000);

  @override
  String get nfcHinweis => 'Handy an den Tag halten.';

  @override
  Future<void> nfcTag(NfcGriff t) async {
    final a = tagAdresse(t.inhalt), jetzt = DateTime.now();
    // Liegt das Handy noch auf dem Tag, meldet ihn das Gerät mehrmals
    if ((a ?? '') == _letzte && jetzt.difference(_zeit).inMilliseconds < 2000) {
      _zeit = jetzt;
      return;
    }
    _letzte = a ?? '';
    _zeit = jetzt;
    unawaited(HapticFeedback.mediumImpact());
    if (materialLinkAus(a) == null) return matHinweis(context, 'Auf diesem Tag steht kein Material.', fehler: true);
    await widget.code(a!, tag: true);
  }

  Future<void> _qr() async {
    final roh = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const MatQrScannen()));
    if (roh != null && mounted) await widget.code(roh, tag: false);
  }

  Future<void> _nummer() async {
    final n = await inputDlg(context, 'Inventar-Nr. eingeben', label: 'Inventar-Nr.', laenge: 30);
    if (n != null && n.trim().isNotEmpty && mounted) await widget.code(n.trim(), tag: false);
  }

  @override
  Widget build(BuildContext context) {
    final s = nfcStand, t = Theme.of(context).colorScheme;
    return Container(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        decoration: BoxDecoration(color: t.secondaryContainer, borderRadius: BorderRadius.circular(10)),
        child: Row(children: [
          if (s == NfcStand.an) ...[const Icon(Icons.contactless, size: 32, color: matBlau), const SizedBox(width: 10)],
          Expanded(
              child: s == NfcStand.an && !nfcLiest
                  ? Align(alignment: Alignment.centerLeft, child: FilledButton(onPressed: nfcStarten, child: Text(nfcBegonnen ? 'Weiter lesen' : 'NFC-Tags lesen')))
                  : s == NfcStand.aus
                      ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          const Text('NFC ist ausgeschaltet.'),
                          TextButton(onPressed: nfcEinstellungen, child: const Text('Einstellungen öffnen')),
                        ])
                      : Text(s == NfcStand.an ? widget.text : 'QR-Code scannen oder Inventar-Nr. eingeben.', style: const TextStyle(fontWeight: FontWeight.w600))),
          IconButton(onPressed: _qr, icon: const Icon(Icons.qr_code_scanner), tooltip: trn('QR-Code scannen')),
          IconButton(onPressed: _nummer, icon: const Icon(Icons.keyboard), tooltip: trn('Inventar-Nr. eingeben')),
        ]));
  }
}

/// Einen Tag lesen: liefert die Adresse oder null. «Stattdessen QR-Code» öffnet die Kamera.
Future<String?> matTagLesen(BuildContext c) => showModalBottomSheet<String>(context: c, isScrollControlled: true, builder: (_) => const _TagBlatt());

class _TagBlatt extends StatefulWidget {
  const _TagBlatt();
  @override
  State<_TagBlatt> createState() => _TagBlattState();
}

class _TagBlattState extends State<_TagBlatt> with MatNfc {
  String? _fehler;

  @override
  void initState() {
    super.initState();
    if (Nfc.i.fenster) unawaited(nfcStarten());
  }

  @override
  String get nfcHinweis => 'Handy an den Tag halten.';

  @override
  Future<void> nfcTag(NfcGriff t) async {
    unawaited(HapticFeedback.mediumImpact());
    final a = tagAdresse(t.inhalt);
    if (materialLinkAus(a) == null) {
      setState(() => _fehler = 'Auf diesem Tag steht kein Material.');
    } else {
      Navigator.pop(context, a);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
      child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('NFC-Tag lesen', textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 14),
            const Icon(Icons.contactless, size: 96, color: matBlau),
            const SizedBox(height: 10),
            Text(nfcStand == NfcStand.aus ? 'NFC ist ausgeschaltet.' : 'Handy mit der Rückseite an den Tag halten, beim iPhone mit der Oberkante.', textAlign: TextAlign.center),
            if (_fehler != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_fehler!, textAlign: TextAlign.center, style: const TextStyle(color: accRed))),
            const SizedBox(height: 14),
            if (nfcStand == NfcStand.aus) FilledButton(onPressed: nfcEinstellungen, child: const Text('Einstellungen öffnen')),
            if (nfcStand == NfcStand.an && !nfcLiest) FilledButton(onPressed: nfcStarten, child: const Text('Nochmals lesen')),
            OutlinedButton.icon(
                onPressed: () async {
                  final roh = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const MatQrScannen()));
                  if (roh != null && context.mounted) Navigator.pop(context, roh);
                },
                icon: const Icon(Icons.qr_code_scanner),
                label: const Text('Stattdessen QR-Code scannen')),
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
          ])));
}

/// Personen wählen, mit Suche; null = abgebrochen
Future<Set<String>?> matPersonen(BuildContext c, List<J> alle, Set<String> gewaehlt) async {
  final w = {...gewaehlt};
  var suche = '';
  final ok = await formDlg(
      c,
      'An wen?',
      (dc, ss) => Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                onChanged: (v) => ss(() => suche = v.trim().toLowerCase()),
                style: const TextStyle(fontSize: 16),
                decoration: InputDecoration(labelText: trn('Suchen'), prefixIcon: const Icon(Icons.search), isDense: true)),
            for (final p in alle.where((p) => matS(p['name']).toLowerCase().contains(suche)))
              CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: w.contains(p['id']),
                  onChanged: (v) => ss(() => v == true ? w.add(matS(p['id'])) : w.remove(p['id'])),
                  title: Text(matS(p['name']))),
          ]),
      ok: 'Übernehmen');
  return ok ? w : null;
}

/// Text mit Platzhaltern
String matT(String vorlage, List<Object> werte) => trMit(vorlage, [for (final w in werte) '$w']);
