// Native Einsatz-App: Alarm im Vollbild. Teil von map_page.dart (Extension auf _IncPageState, Felder und Overrides bleiben in der Klasse).
part of 'map_page.dart';

extension _IncAlarm on _IncPageState {
  /// Einrückoptionen im Alarm-Vollbild: nur für den angezeigten Einsatz, solange man nicht teilnimmt (nicht für die Übungsleitung),
  /// dieselben wie in der Karte «Teilnahme» des Menüs (aktive Optionen der Kategorie des Einsatzes)
  List<J> _alarmModes(AlarmItem a) {
    final id = int.tryParse(RegExp(r'^i:(\d+)$').firstMatch(a.key)?.group(1) ?? '');
    if (id == null || ji(s.inc?['id']) != id || s.joined || s.exLead || jb(s.st?['blocked'])) return const [];
    return s.iModes.where((x) => jb(x['active'])).toList();
  }


  /// Direkt aus dem Alarm annehmen: wie _join im Menü, danach quittieren und das Einsatzgebiet zeigen
  /// (Teilen im Hintergrund startet IncStore nach dem Polling selbst, _trackNow)
  Future<void> _alarmJoin(AlarmItem a, J x) async {
    if (_alarmBusy) return;
    final o = s.myInc, i = s.inc;
    if (o != null && i != null && ji(o['id']) != ji(i['id']) &&
        !await confirmDlg(context, 'Du nimmst an «${js(o['kind_name'])}: ${js(o['message'])}» teil. Diesen Einsatz annehmen und den anderen verlassen?', ok: 'Annehmen')) {
      return;
    }
    _upd(() {
      _alarmBusy = true;
      s.alarmFehler = null;
    });
    final r = await s.act('incident/join', {'mode': x['code']}, null, true);
    if (!mounted) return;
    _upd(() => _alarmBusy = false);
    // Fehler im Vollbild statt als Hinweis. Kein Netz: die Annahme ist vorgemerkt, geht automatisch hinaus und schliesst
    // dann den Alarm (IncStore.ausgangSenden); bis dahin bleibt er stehen.
    if (r == null) {
      _upd(() => s.alarmFehler = s.vorgemerkt ? null : (s.letzterFehler ?? 'Annehmen fehlgeschlagen'));
      return;
    }
    if (s.alarm?.key == a.key) await s.ackAlarm();
    if (mounted) focusArea();
  }

  /// Reihenfolge im Alarm (Issue #180): die vorgeschlagene Option zuerst (Server: letzte eigene Teilnahme, sonst Standardoption
  /// des Einsatztyps), dann die übrigen wie konfiguriert
  List<J> _alarmOrder(List<J> ms) {
    final v = js(s.st?['suggest']), i = ms.indexWhere((x) => x['code'] == v);
    return i <= 0 ? ms : [ms[i], ...ms.take(i), ...ms.skip(i + 1)];
  }

  /// «1 kommt», «3 kommen» (Einzahl und Mehrzahl als eigene Texte, damit auch die Übersetzung stimmt)
  String _kommen(int n, {bool nicht = false}) => '$n ${n == 1 ? 'kommt' : 'kommen'}${nicht ? ' nicht' : ''}';

  /// Taste einer Einrückoption mit Zähler, wie viele schon mit ihr kommen
  Widget _alarmOpt(AlarmItem a, J x, double h, double fs, {BuildContext? sheet}) {
    final n = s.modeCount(js(x['code'])), ab = s.mindestrang('einrueckoption', x), zu = s.gesperrt('einrueckoption', x) != null;
    return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: FilledButton(
            key: Key('alarm-opt-${x['code']}'),
            style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black, disabledBackgroundColor: zu ? Colors.white54 : null, disabledForegroundColor: zu ? Colors.black87 : null, minimumSize: Size.fromHeight(h), padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8)),
            onPressed: _alarmBusy || zu
                ? null
                : () {
                    if (sheet != null) Navigator.pop(sheet);
                    _alarmJoin(a, x);
                  },
            child: Row(children: [
              Expanded(
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('Annehmen: ${js(x['name'])}${jb(x['share_location']) ? '' : ' (ohne Standort)'}',
                    textAlign: TextAlign.center, style: TextStyle(fontSize: fs, fontWeight: FontWeight.w600)),
                if (ab != null) m.Text('${zu ? '🔒 ' : ''}${rangAb(ab)}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 14)),
              ])),
              if (n > 0) ...[
                const SizedBox(width: 8),
                Semantics(
                    label: tr(_kommen(n)),
                    child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(color: const Color(0xFF1E7A4C), borderRadius: BorderRadius.circular(14)),
                        child: Text('$n', style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)))),
              ],
            ])));
  }

  /// Übrige Einrückoptionen als Blatt, damit der Alarm auch mit vielen Optionen nicht scrollt
  Future<void> _alarmMehr(AlarmItem a, List<J> rest) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (c) => SafeArea(
          child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Padding(padding: const EdgeInsets.only(bottom: 12), child: Text('Weitere Optionen', style: Theme.of(c).textTheme.titleMedium)),
                for (final x in rest) _alarmOpt(a, x, 60, 18, sheet: c),
              ]))));

  /// Antwort auf das Aufgebot (Issue #180): «komme nicht» bzw. «komme später»; quittiert den Alarm (Ton aus, keine Wiederholung)
  /// und bietet 5 s «Rückgängig» an. Keine Rückfrage (Stress, Handschuhe).
  Future<void> _alarmReply(AlarmItem a, String route, [J? body]) async {
    if (_alarmBusy) return;
    _upd(() {
      _alarmBusy = true;
      s.alarmFehler = null;
    });
    final r = await s.act(route, body, null, true);
    if (!mounted) return;
    _upd(() => _alarmBusy = false);
    if (r == null && !s.vorgemerkt) {
      _upd(() => s.alarmFehler = s.letzterFehler ?? 'Rückmeldung fehlgeschlagen');
      return;
    }
    if (s.alarm?.key == a.key) await s.ackAlarm();
    if (!mounted) return;
    final m = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    m.showSnackBar(SnackBar(
        duration: const Duration(seconds: 5),
        content: Text(s.vorgemerkt
            ? 'Kein Netz: wird gesendet, sobald die Verbindung zurück ist.'
            : route == 'incident/decline'
                ? 'Du hast abgesagt.'
                : 'Du kommst später (ca. ${fmtHM(jn(s.reply['comes_at']))}).'),
        action: s.vorgemerkt ? null : SnackBarAction(label: tr('Rückgängig'), onPressed: () => s.act('incident/reply/undo', null, 'Rückmeldung zurückgenommen'))));
  }

  /// «Komme später»: Stufen des Einsatztyps, dazu freie Minuten bis zum Höchstwert (0 = keine freie Eingabe)
  Future<void> _alarmSpaeter(AlarmItem a) async {
    final steps = [for (final x in (s.st?['later_steps'] as List? ?? const [15, 30, 60])) ji(x) ?? 0].where((x) => x > 0).toList();
    final max = ji(s.st?['later_max']) ?? 240;
    final m = await showModalBottomSheet<int>(context: context, isScrollControlled: true, builder: (c) => SpaeterBlatt(steps: steps, max: max));
    if (m != null && mounted) await _alarmReply(a, 'incident/later', {'minutes': m});
  }

  /// Notruf im Alarm-Vollbild (Issue #240): Distanz, Zeigen und Navigation zur auslösenden Person
  List<Widget> _sosAlarm(AlarmItem a) {
    final id = int.tryParse(RegExp(r'^x:(\d+)$').firstMatch(a.key)?.group(1) ?? ''), x = id == null ? null : sosById(s, id), p = x == null ? null : sosPos(x);
    if (x == null) return const [];
    final d = sosDist(s, x), st = OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white, width: 1.5));
    return [
      const SizedBox(height: 12),
      Text([sosAgo(s, x), if (d.isNotEmpty) '$d entfernt', if (p == null) 'ohne Standort'].join(' · '), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 18)),
      if (p != null) ...[
        const SizedBox(height: 16),
        Wrap(alignment: WrapAlignment.center, spacing: 10, runSpacing: 10, children: [
          OutlinedButton(
              style: st,
              onPressed: () async {
                await s.ackAlarm();
                centerOn(p, zoom: 16);
              },
              child: const Text('Quittieren und zeigen')),
          if (s.feat('nav'))
            OutlinedButton(
                style: st,
                onPressed: () async {
                  await s.ackAlarm();
                  await navGo(s, p.latitude, p.longitude, 'SOS ${js(x['name'])}');
                },
                child: const Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.navigation), SizedBox(width: 6), Text('Navigieren')])),
        ]),
      ],
    ];
  }

  Widget _alarmHinweis(String text, IconData icon) => Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Semantics(
          liveRegion: true,
          child: Container(
              key: const Key('alarm-hinweis'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: Colors.black26, borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.white, width: 2)),
              child: Row(children: [
                Icon(icon, color: Colors.white, size: 28),
                const SizedBox(width: 10),
                Expanded(child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600))),
              ]))));

  Widget _alarm(AlarmItem a) {
    final ms = _alarmOrder(_alarmModes(a)), reply = ms.isNotEmpty && s.canReply, rs = ms.isEmpty ? null : s.replies;
    final fill = FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black, padding: const EdgeInsets.symmetric(vertical: 16));
    return Positioned.fill(
        child: Material(
            color: a.lvl == 'high' ? const Color(0xF0E65100) : const Color(0xF0B71C1C), // rot, nur «hoch» orange (Issue #226: alle Stufen)
            child: SafeArea(
                child: LayoutBuilder(
                    builder: (c, bc) => SingleChildScrollView(
                        padding: const EdgeInsets.all(24),
                        child: ConstrainedBox(
                            constraints: BoxConstraints(minHeight: math.max(0, bc.maxHeight - 48)),
                            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                              // «Nur quittieren» als kleiner Link im Kopf (Issue #180): Ton aus, Entscheid später im Menü
                              if (ms.isNotEmpty)
                                Align(
                                    alignment: Alignment.centerRight,
                                    child: TextButton.icon(
                                        key: const Key('alarm-still'),
                                        style: TextButton.styleFrom(foregroundColor: Colors.white),
                                        onPressed: _alarmBusy
                                            ? null
                                            : () async {
                                                await s.ackAlarm();
                                                if (s.alarm == null) _sk.currentState?.openDrawer();
                                              },
                                        icon: const Icon(Icons.volume_off),
                                        label: const Text('Ton aus, später entscheiden'))),
                              Icon(Icons.notifications_active, size: ms.isEmpty ? 72 : 48, color: Colors.white),
                              SizedBox(height: ms.isEmpty ? 16 : 8),
                              Text(a.title, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.bold)),
                              const SizedBox(height: 12),
                              Text(a.body, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 20)),
                              const SizedBox(height: 8),
                              Text(widget.account.label, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
                              ..._sosAlarm(a),
                              if (dmAskInfo(s, a.key) case final t?) ...[
                                const SizedBox(height: 12),
                                Text(t, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600)),
                              ],
                              // Zahlen für alle Alarmierten (Issue #180): kommen, später, nicht, keine Antwort
                              if (rs != null) ...[
                                const SizedBox(height: 12),
                                // je Teil eine Spanne, damit jeder für sich übersetzt wird
                                Text.rich(
                                    TextSpan(children: [
                                      for (final (i, t) in [
                                        _kommen(ji(rs['come']) ?? 0),
                                        if ((ji(rs['later']) ?? 0) > 0) '${ji(rs['later'])} später',
                                        if ((ji(rs['no']) ?? 0) > 0) _kommen(ji(rs['no'])!, nicht: true),
                                      ].indexed) ...[
                                        if (i > 0) const TextSpan(text: ' · '),
                                        TextSpan(text: t),
                                      ],
                                    ]),
                                    key: const Key('alarm-zahlen'),
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600)),
                              ],
                              SizedBox(height: ms.isEmpty ? 32 : 20),
                              // Stand der Annahme im Vollbild (vorgemerkt bzw. abgelehnt)
                              if (s.ausgang.eintraege.any((e) => e.art == 'join'))
                                _alarmHinweis('Kein Netz: Deine Annahme ist vorgemerkt und wird automatisch gesendet, sobald die Verbindung zurück ist.',
                                    Icons.schedule_send),
                              if (s.alarmFehler case final f?) _alarmHinweis('Annehmen fehlgeschlagen: $f', Icons.error_outline),
                              // Annehmen direkt im Alarm (Issue #180): der Vorschlag gross, höchstens zwei weitere, der Rest im Blatt
                              if (ms.isNotEmpty) _alarmOpt(a, ms.first, 96, 22),
                              for (final x in ms.skip(1).take(ms.length > 3 ? 2 : 3)) _alarmOpt(a, x, 60, 18),
                              if (ms.length > 3)
                                Padding(
                                    padding: const EdgeInsets.only(bottom: 10),
                                    child: OutlinedButton(
                                        key: const Key('alarm-mehr'),
                                        style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white, width: 1.5), minimumSize: const Size.fromHeight(56)),
                                        onPressed: _alarmBusy ? null : () => _alarmMehr(a, ms.skip(3).toList()),
                                        child: Text('Weitere Optionen (${ms.length - 3})', style: const TextStyle(fontSize: 18)))),
                              if (ms.isNotEmpty) const SizedBox(height: 8),
                              // feste Tasten unten, umrandet statt gefüllt, damit sie sich klar von den Zusagen abheben
                              if (reply)
                                Row(children: [
                                  Expanded(
                                      child: OutlinedButton(
                                          key: const Key('alarm-spaeter'),
                                          style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white, width: 2.5), minimumSize: const Size.fromHeight(72)),
                                          onPressed: _alarmBusy ? null : () => _alarmSpaeter(a),
                                          child: const Text('Komme später', textAlign: TextAlign.center, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)))),
                                  const SizedBox(width: 10),
                                  Expanded(
                                      child: OutlinedButton(
                                          key: const Key('alarm-nicht'),
                                          style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white, width: 2.5), minimumSize: const Size.fromHeight(72)),
                                          onPressed: _alarmBusy ? null : () => _alarmReply(a, 'incident/decline'),
                                          child: const Text('Komme nicht', textAlign: TextAlign.center, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)))),
                                ]),
                              if (ms.isEmpty)
                                FilledButton(
                                      style: fill.copyWith(padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 18))),
                                      onPressed: () async {
                                        await s.ackAlarm();
                                        if (s.alarm == null && a.key.startsWith('i:')) _sk.currentState?.openDrawer();
                                      },
                                      // eigene Totmann-Rückfrage (Issue #242): Quittieren = «OK» an den Server
                                      child: Text(a.key.startsWith('d:') ? 'OK – alles in Ordnung' : 'Quittieren', style: const TextStyle(fontSize: 20))),
                            ])))))));
  }
}
