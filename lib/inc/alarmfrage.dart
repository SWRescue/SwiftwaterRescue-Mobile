// Rückfrage an die Einsatzleitung bei einem weiteren Alarm: Karte unten im Bild mit Restzeit und zwei Antworten. Sie bleibt, bis jemand
// geantwortet hat oder der Alarm auslöst; Notruf und Kopfzeile oben bleiben frei. Zustand und Ton: store_alarmfrage.dart.
import 'dart:async';

import 'package:flutter/material.dart' hide Text;

import 'alarmfrage_regeln.dart';
import 'store.dart';
import 'util.dart';
import '../i18n.dart';

const _rot = Color(0xFFB3261E), _dunkel = Color(0xFF8E0F0F);

class AlarmfrageKarten extends StatefulWidget {
  const AlarmfrageKarten({super.key, required this.s});
  final IncStore s;
  @override
  State<AlarmfrageKarten> createState() => _AlarmfrageKartenState();
}

class _AlarmfrageKartenState extends State<AlarmfrageKarten> {
  late final Timer _uhr;
  final _wahl = <int, int>{}; // Frage: gewählter Einsatz
  bool _sendet = false;

  IncStore get s => widget.s;

  @override
  void initState() {
    super.initState();
    _uhr = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _uhr.cancel();
    super.dispose();
  }

  Future<void> _antworten(J f, {int? einsatz}) async {
    setState(() => _sendet = true);
    await s.afAntwort(f, einsatz: einsatz);
    if (mounted) setState(() => _sendet = false);
  }

  Widget _entschieden(J f) => Material(
      key: Key('af-entscheid-${f['id']}'),
      elevation: 4,
      borderRadius: BorderRadius.circular(12),
      child: ListTile(
          title: Semantics(liveRegion: true, child: Text(afEntscheid(f), style: const TextStyle(fontWeight: FontWeight.w700))),
          subtitle: Text(js(f['subject'])),
          trailing: IconButton(tooltip: tr('Schliessen'), onPressed: () => s.afSchliessen(f), icon: const Icon(Icons.close))));

  Widget _frage(J f) {
    final einsaetze = jl(f['incs']), rest = afRest(f, DateTime.now().millisecondsSinceEpoch), id = ji(f['id'])!;
    final gewaehlt = einsaetze.length == 1 ? ji(einsaetze.first['id']) : (einsaetze.any((e) => ji(e['id']) == _wahl[id]) ? _wahl[id] : null);
    final text = js(f['text']), adr = js(jm(f['ort'] ?? const <String, dynamic>{})['adr']);
    const weiss = TextStyle(color: Colors.white, fontSize: 16);
    return Material(
        key: Key('af-$id'),
        color: _rot,
        elevation: 6,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: const BorderSide(color: Colors.white, width: 2)),
        child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(child: Semantics(liveRegion: true, child: Text(afTitel, style: weiss.copyWith(fontWeight: FontWeight.w800)))),
                IconButton(key: Key('af-ton-$id'), tooltip: tr('Ton aus'), color: Colors.white, onPressed: () => unawaited(s.afTonAus()), icon: const Icon(Icons.volume_off)),
              ]),
              Text(rest > 0 ? 'Löst in ${rest ~/ 60}:${(rest % 60).toString().padLeft(2, '0')} von selbst aus' : 'Löst jetzt aus …',
                  key: Key('af-rest-$id'), style: weiss.copyWith(fontSize: 20, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Container(
                      constraints: const BoxConstraints(maxHeight: 170),
                      decoration: BoxDecoration(color: _dunkel, borderRadius: BorderRadius.circular(8)),
                      padding: const EdgeInsets.all(8),
                      child: SingleChildScrollView(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(js(f['subject']), style: weiss.copyWith(fontWeight: FontWeight.w800)),
                        if (text.isNotEmpty && text != js(f['subject'])) Text(text, style: weiss),
                        if (adr.isNotEmpty) Text('${tr('Einsatzort')}: $adr', style: weiss.copyWith(fontWeight: FontWeight.w700)),
                      ]))),
              const SizedBox(height: 8),
              if (einsaetze.length == 1) Text('${tr('Laufender Einsatz')}: ${afEinsatzText(einsaetze.first)}', style: weiss),
              if (einsaetze.length > 1)
                DropdownButton<int>(
                    key: Key('af-wahl-$id'),
                    value: gewaehlt,
                    isExpanded: true,
                    dropdownColor: _dunkel,
                    iconEnabledColor: Colors.white,
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: Colors.white),
                    hint: Text('Zu welchem Einsatz könnte er gehören?', style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: Colors.white)),
                    items: [for (final e in einsaetze) DropdownMenuItem(value: ji(e['id']), child: Text(afEinsatzText(e), overflow: TextOverflow.ellipsis))],
                    onChanged: (v) => setState(() => _wahl[id] = v!)),
              const SizedBox(height: 8),
              FilledButton(
                  key: Key('af-eigenes-$id'),
                  style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: _dunkel, minimumSize: const Size.fromHeight(56)),
                  onPressed: _sendet ? null : () => unawaited(_antworten(f)),
                  child: const Text('Eigenes Ereignis: jetzt auslösen', textAlign: TextAlign.center, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
              const SizedBox(height: 8),
              OutlinedButton(
                  key: Key('af-gehoert-$id'),
                  style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white, disabledForegroundColor: Colors.white60, side: const BorderSide(color: Colors.white, width: 2), minimumSize: const Size.fromHeight(56)),
                  onPressed: _sendet || gewaehlt == null ? null : () => unawaited(_antworten(f, einsatz: gewaehlt)),
                  child: const Text('Gehört zu diesem Einsatz', textAlign: TextAlign.center, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
            ])));
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
      builder: (_, b) => Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 480, maxHeight: b.maxHeight),
              child: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                for (final f in s.alarmfragen) Padding(padding: const EdgeInsets.only(top: 8), child: afOffen(f) ? _frage(f) : _entschieden(f)),
              ])))));
}
