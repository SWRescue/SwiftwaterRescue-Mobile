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
    final ms = _alarmModes(a);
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
                              const Icon(Icons.notifications_active, size: 72, color: Colors.white),
                              const SizedBox(height: 16),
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
                              const SizedBox(height: 32),
                              // Stand der Annahme im Vollbild (vorgemerkt bzw. abgelehnt)
                              if (s.ausgang.eintraege.any((e) => e.art == 'join'))
                                _alarmHinweis('Kein Netz: Deine Annahme ist vorgemerkt und wird automatisch gesendet, sobald die Verbindung zurück ist.',
                                    Icons.schedule_send),
                              if (s.alarmFehler case final f?) _alarmHinweis('Annehmen fehlgeschlagen: $f', Icons.error_outline),
                              // Annehmen direkt im Alarm: eine Taste je Einrückoption
                              for (final x in ms) ...[
                                FilledButton(
                                    style: fill,
                                    onPressed: _alarmBusy ? null : () => _alarmJoin(a, x),
                                    child: Text('Annehmen: ${js(x['name'])}${jb(x['share_location']) ? '' : ' (ohne Standort)'}',
                                        textAlign: TextAlign.center, style: const TextStyle(fontSize: 18))),
                                const SizedBox(height: 10),
                              ],
                              if (ms.isNotEmpty) const SizedBox(height: 8),
                              ms.isEmpty
                                  ? FilledButton(
                                      style: fill.copyWith(padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 18))),
                                      onPressed: () async {
                                        await s.ackAlarm();
                                        if (s.alarm == null && a.key.startsWith('i:')) _sk.currentState?.openDrawer();
                                      },
                                      // eigene Totmann-Rückfrage (Issue #242): Quittieren = «OK» an den Server
                                      child: Text(a.key.startsWith('d:') ? 'OK – alles in Ordnung' : 'Quittieren', style: const TextStyle(fontSize: 20)))
                                  : OutlinedButton(
                                      style: OutlinedButton.styleFrom(
                                          foregroundColor: Colors.white, side: const BorderSide(color: Colors.white, width: 1.5), padding: const EdgeInsets.symmetric(vertical: 16)),
                                      onPressed: _alarmBusy
                                          ? null
                                          : () async {
                                              await s.ackAlarm();
                                              if (s.alarm == null) _sk.currentState?.openDrawer();
                                            },
                                      child: const Text('Nur quittieren', style: TextStyle(fontSize: 18))),
                            ])))))));
  }
}
