// NFC-Tags beschreiben: Liste des Materials und der Lagerorte ohne Tag, dann ein Tag nach dem anderen. Die App prüft Platz und
// Schreibschutz, fragt vor dem Überschreiben, liest zur Kontrolle zurück und meldet den Tag erst danach dem Server.
import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';

import '../i18n.dart';
import '../materiallink.dart';
import '../nfc.dart';
import '../sys.dart' show nfcEinstellungen;
import 'ctx.dart';
import 'material_basis.dart';
import 'mein_material.dart' show MatQrScannen, matZeit;
import 'util.dart';

const matOrtArten = {'standort': 'Standort', 'fahrzeug': 'Fahrzeug', 'fach': 'Fach', 'set': 'Set'};
const matOrtZeichen = {'standort': Icons.home_work_outlined, 'fahrzeug': Icons.directions_car_outlined, 'fach': Icons.shelves, 'set': Icons.inventory_2_outlined};

/// Was der Tag tragen soll: ein Eintrag der Kurzliste
class MatTagZiel {
  MatTagZiel.stueck(J g)
      : id = matS(g['id']),
        kennung = matS(g['kennung']),
        titel = matName(g),
        ziel = MatZiel.stueck;
  MatTagZiel.ort(J o)
      : id = matS(o['id']),
        kennung = matS(o['kennung']),
        titel = matS(o['name']),
        ziel = MatZiel.ort;
  final String id, kennung, titel;
  final MatZiel ziel;
}

class MatTagsSeite extends StatefulWidget {
  const MatTagsSeite({super.key, required this.z});
  final MatZugang z;
  @override
  State<MatTagsSeite> createState() => _MatTagsSeiteState();
}

class _MatTagsSeiteState extends State<MatTagsSeite> {
  MatListe? _l;
  String? _err;
  bool _orte = false;
  final _suche = TextEditingController();

  @override
  void initState() {
    super.initState();
    _laden();
  }

  @override
  void dispose() {
    _suche.dispose();
    super.dispose();
  }

  Future<void> _laden() async {
    try {
      final l = await MatListe.laden(widget.z.api);
      if (mounted) setState(() => (_l = l, _err = null));
    } catch (e) {
      if (mounted) setState(() => _err = matFehler(e));
    }
  }

  List<J> get _alle => _orte ? _l!.tagOrte : _l!.stuecke;
  MatTagZiel _ziel(J x) => _orte ? MatTagZiel.ort(x) : MatTagZiel.stueck(x);

  /// Beschreiben, danach auf Wunsch gleich das nächste ohne Tag
  Future<void> _beschreiben(MatTagZiel erstes) async {
    MatTagZiel? z = erstes;
    while (z != null && mounted) {
      final jetzt = z;
      final offen = _alle.where((x) => x['nfcTagAm'] == null && x['id'] != jetzt.id).map(_ziel).toList();
      final i = _alle.indexWhere((x) => x['id'] == jetzt.id);
      final danach = i < 0 ? null : _alle.skip(i + 1).where((x) => x['nfcTagAm'] == null).map(_ziel).firstOrNull;
      final naechstes = danach ?? offen.firstOrNull;
      final weiter = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => MatTagSchreiben(z: widget.z, ziel: jetzt, liste: _l, weiter: naechstes?.titel)));
      if (!mounted) return;
      await _laden();
      if (!mounted) return;
      z = weiter == true ? naechstes : null;
    }
  }

  Future<void> _qr() async {
    final roh = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const MatQrScannen()));
    if (roh == null || !mounted || _l == null) return;
    final f = _l!.finden(widget.z, roh, tag: false);
    if (f.fehler != null) return matHinweis(context, f.fehler!, fehler: true);
    if (f.ort?['art'] == 'set') return matHinweis(context, 'Ein Set trägt den Tag am Gegenstand, nicht am Inhalt.', fehler: true);
    setState(() => _orte = f.ort != null);
    await _beschreiben(f.ort != null ? MatTagZiel.ort(f.ort!) : MatTagZiel.stueck(f.stueck!));
  }

  Widget _zeile(J x) {
    final am = x['nfcTagAm'];
    final wo = _orte ? tr(matOrtArten[x['art']] ?? '') : _l!.ortName(x['lagerortId']);
    return MatZeile(
        am != null ? Icons.contactless : (_orte ? matOrtZeichen[x['art']] ?? Icons.shelves : Icons.sell_outlined),
        am != null ? matBlau : Colors.blueGrey,
        _ziel(x).titel,
        [if (wo.isNotEmpty) wo, if (am != null) matT('beschrieben am {0}', [matZeit(am, zeit: false)])].join(' · '),
        rechts: smallBtn(am == null ? 'Beschreiben' : 'Neu beschreiben', () => _beschreiben(_ziel(x))));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('NFC-Tags beschreiben')),
      body: MatLaden(
          daten: _l,
          fehler: _err,
          nochmals: _laden,
          bauen: () {
            final q = _suche.text.trim().toLowerCase();
            final mit = _alle.where((x) => x['nfcTagAm'] != null).length;
            final treffer = _alle.where((x) => q.isEmpty || '${_ziel(x).titel} ${_l!.ortName(x['lagerortId'])}'.toLowerCase().contains(q)).toList();
            final ohne = treffer.where((x) => x['nfcTagAm'] == null).toList(), fertig = treffer.where((x) => x['nfcTagAm'] != null).toList();
            return [
              Wrap(spacing: 6, children: [
                ChoiceChip(label: const Text('Material'), selected: !_orte, onSelected: (_) => setState(() => _orte = false)),
                ChoiceChip(label: const Text('Lagerorte'), selected: _orte, onSelected: (_) => setState(() => _orte = true)),
              ]),
              matFortschritt(matT(_orte ? '{0} von {1} Lagerorten mit NFC-Tag' : '{0} von {1} Stücken mit NFC-Tag', [mit, _alle.length]), mit, _alle.length),
              Row(children: [
                Expanded(
                    child: TextField(
                        controller: _suche,
                        onChanged: (_) => setState(() {}),
                        style: const TextStyle(fontSize: 16),
                        decoration: InputDecoration(labelText: trn('Suchen'), border: const OutlineInputBorder(), isDense: true))),
                IconButton(onPressed: _qr, icon: const Icon(Icons.qr_code_scanner), tooltip: trn('QR-Code scannen')),
              ]),
              matTitel(context, matT('Ohne NFC-Tag ({0})', [ohne.length])),
              if (ohne.isEmpty) const Mut('Hier ist nichts ohne Tag.'),
              for (final x in ohne) _zeile(x),
              if (fertig.isNotEmpty) ...[matTitel(context, matT('Mit NFC-Tag ({0})', [fertig.length])), for (final x in fertig) _zeile(x)],
            ];
          }));
}

/// Einen Tag beschreiben. Liefert true, wenn gleich das nächste folgen soll.
class MatTagSchreiben extends StatefulWidget {
  const MatTagSchreiben({super.key, required this.z, required this.ziel, this.liste, this.weiter});
  final MatZugang z;
  final MatTagZiel ziel;

  /// Für den Namen des Materials, das bisher auf dem Tag steht
  final MatListe? liste;

  /// Name des nächsten Eintrags ohne Tag
  final String? weiter;
  @override
  State<MatTagSchreiben> createState() => _MatTagSchreibenState();
}

class _MatTagSchreibenState extends State<MatTagSchreiben> with MatNfc {
  late final MaterialLink? _link = widget.z.link(widget.ziel.ziel, widget.ziel.kennung);
  late final TagAuftrag? _a = _link == null ? null : TagAuftrag(_link);
  String? _meldung, _serverFehler;
  bool _fehler = false, _gemeldet = false, _meldet = false;

  @override
  String get nfcHinweis => 'Handy ruhig an den Tag halten.';

  @override
  Future<void> nfcTag(NfcGriff t) async {
    final a = _a;
    if (a == null || a.beschrieben && !a.sperreOffen) return;
    final s = await a.antippen(t);
    if (a.beschrieben || s == TagSchritt.nochmals) NfcRunde.gesehen(a.link.adresse);
    if (!mounted) return;
    unawaited(HapticFeedback.mediumImpact());
    final (text, fehler) = switch (s) {
      TagSchritt.beschrieben => (a.sperreOffen ? 'Tag kurz wegnehmen und nochmals antippen, damit die App die Sperre prüft.' : null, false),
      TagSchritt.nochmals => ('Der Tag war neu und ist jetzt vorbereitet. Tippe ihn zur Kontrolle nochmals an.', false),
      TagSchritt.schreibgeschuetzt => ('Dieser Tag ist gesperrt und lässt sich nicht beschreiben. Nimm einen anderen.', true),
      TagSchritt.zuKlein => (matT('Dieser Tag ist zu klein: {0} Byte Platz, nötig sind {1}. Nimm einen NTAG215.', [a.platz ?? 0, a.groesse]), true),
      TagSchritt.ungeeignet => ('Dieser Tag passt nicht. Geeignet sind NTAG213, NTAG215 und NTAG216.', true),
      TagSchritt.kontrolleFalsch => ('Die Kontrolle ist fehlgeschlagen. Halte das Handy ruhig und tippe den Tag nochmals an.', true),
      TagSchritt.fehler => ('Das Schreiben ist fehlgeschlagen. Halte das Handy ruhig und tippe den Tag nochmals an.', true),
      TagSchritt.gesperrt => (null, false),
      TagSchritt.nichtGesperrt => ('Der Tag lässt sich weiterhin beschreiben, die Sperre hat nicht gewirkt.', true),
      TagSchritt.andererTag => ('Das ist ein anderer Tag. Tippe den eben beschriebenen an.', true),
      TagSchritt.anderesMaterial || TagSchritt.fremderInhalt => (null, false),
    };
    setState(() => (_meldung = text, _fehler = fehler));
    if (s == TagSchritt.anderesMaterial || s == TagSchritt.fremderInhalt) return unawaited(_nachfragen(s, a));
    if (a.beschrieben && !a.sperreOffen && nfcLiest && Nfc.i.fenster) unawaited(nfcStoppen());
    if (a.beschrieben && !_gemeldet) unawaited(_melden());
  }

  Future<void> _nachfragen(TagSchritt s, TagAuftrag a) async {
    if (Nfc.i.fenster) await nfcStoppen(); // das Fenster von iOS läge über der Frage
    if (!mounted) return;
    final d = a.anderes;
    final x = d == null ? null : (d.ziel == MatZiel.ort ? widget.liste?.ort(d.kennung) : widget.liste?.stueck(d.kennung));
    final name = x == null ? tr('anderem Material') : (d!.ziel == MatZiel.ort ? matS(x['name']) : matName(x));
    final ja = await confirmDlg(
        context,
        s == TagSchritt.anderesMaterial
            ? matT('Dieser Tag gehört zu {0}. Überschreibst du ihn, führt er zu {1}, und das andere steht danach ohne NFC-Tag da.', [name, widget.ziel.titel])
            : matT('Auf diesem Tag steht schon etwas anderes. Überschreibst du ihn, führt er zu {0}.', [widget.ziel.titel]),
        title: 'Tag überschreiben?',
        ok: 'Überschreiben',
        danger: true);
    if (!mounted) return;
    if (ja) a.ueberschreiben();
    setState(() => _meldung = ja ? 'Tippe den Tag zum Überschreiben nochmals an.' : 'Nicht überschrieben. Nimm einen anderen Tag.');
    if (Nfc.i.fenster && ja) await nfcStarten();
  }

  Future<void> _melden() async {
    if (_meldet) return;
    setState(() => (_meldet = true, _serverFehler = null));
    try {
      await widget.z.api.call('material/nfc', body: {'id': widget.ziel.id, 'ort': widget.ziel.ziel == MatZiel.ort, 'ersetzt': _a!.ersetzt});
      _gemeldet = true;
    } catch (e) {
      _serverFehler = matFehler(e);
    }
    if (mounted) setState(() => _meldet = false);
  }

  Widget _schritt(bool fertig, String text, {bool fehler = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(children: [
        Icon(fehler ? Icons.error : (fertig ? Icons.check_circle : Icons.radio_button_unchecked), color: fehler ? accRed : (fertig ? okGreen : Colors.grey)),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: const TextStyle(fontSize: 16))),
      ]));

  @override
  Widget build(BuildContext context) {
    final a = _a, da = a?.beschrieben ?? false, fertig = da && _gemeldet && !a!.sperreOffen;
    return Scaffold(
        appBar: AppBar(title: Text(widget.ziel.titel)),
        body: ListView(padding: const EdgeInsets.all(12), children: [
          if (a == null)
            const Text('Bitte neu anmelden', style: TextStyle(color: accRed))
          else ...[
            if (nfcStand == NfcStand.fehlt) const Text('Dieses Gerät hat kein NFC.', style: TextStyle(color: accRed)),
            if (nfcStand == NfcStand.aus) MCard(title: 'NFC ist ausgeschaltet.', buttons: [FilledButton(onPressed: nfcEinstellungen, child: const Text('Einstellungen öffnen'))]),
            if (nfcStand == NfcStand.an && (!da || a.sperreOffen))
              nfcLiest
                  ? Row(children: [
                      const Icon(Icons.contactless, size: 40, color: matBlau),
                      const SizedBox(width: 10),
                      Expanded(child: Text(a.sperreOffen ? 'Zur Kontrolle nochmals antippen.' : 'Handy ruhig an den Tag halten.', style: const TextStyle(fontWeight: FontWeight.w600))),
                    ])
                  : FilledButton.icon(onPressed: nfcStarten, icon: const Icon(Icons.contactless), label: Text(nfcBegonnen ? 'Weiter' : 'Tag beschreiben')),
            if (_meldung != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_meldung!, style: TextStyle(color: _fehler ? accRed : null))),
            MCard(title: 'NFC-Tag', children: [
              _schritt(da, 'Beschrieben und zur Kontrolle gelesen'),
              _schritt(_gemeldet, _meldet ? 'Dem Server melden …' : (_serverFehler != null ? 'Dem Server nicht gemeldet' : 'Dem Server gemeldet'), fehler: _serverFehler != null),
              if (a.sperren || a.gesperrt != null)
                _schritt(a.gesperrt == true, a.gesperrt == false ? 'Nicht gesperrt' : 'Tag ist gesperrt', fehler: a.gesperrt == false),
              if (a.nichtSperrbar) const Mut('Dieser Tag lässt sich nicht sperren. Er ist trotzdem gültig.'),
              if (_serverFehler != null) ...[
                Text(_serverFehler!, style: const TextStyle(color: accRed)),
                Align(alignment: Alignment.centerLeft, child: FilledButton(onPressed: _meldet ? null : _melden, child: const Text('Erneut melden'))),
              ],
            ]),
            SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                value: a.sperren,
                onChanged: da ? null : (v) => setState(() => a.sperren = v),
                title: const Text('Tag danach sperren'),
                subtitle: const Mut('Endgültig: Ein gesperrter Tag lässt sich nie mehr ändern. Bekommt der Server eine neue Adresse, braucht es neue Tags.')),
          ],
        ]),
        bottomNavigationBar: !fertig
            ? null
            : widget.weiter != null
                ? matHaupt(matT('Weiter mit {0}', [widget.weiter!]), () => Navigator.pop(context, true))
                : matHaupt('Fertig', () => Navigator.pop(context, false)));
  }
}
