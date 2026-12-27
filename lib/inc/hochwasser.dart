// Fenster «Hochwasser» der nativen Einsatz-App (SWRescue/SwiftwaterRescue#248, Gegenstück zu hochwasser-fenster.ts der Web-App):
// überflutete Fläche, eigene Pegelpunkte, Sperren und Gefahren. Regeln: hochwasser_regeln.dart, Zustand: store_hochwasser.dart.
import 'dart:async';

import 'package:flutter/material.dart' hide Text;

import '../i18n.dart';
import 'ctx.dart';
import 'flaeche.dart';
import 'gefahren.dart';
import 'hochwasser_bausteine.dart';
import 'pegelpunkte.dart';
import 'sperren.dart';
import 'store.dart';

class HochwasserPanel extends StatefulWidget {
  const HochwasserPanel({super.key, required this.s, required this.map});
  final IncStore s;
  final MapCtl map;
  @override
  State<HochwasserPanel> createState() => _HochwasserPanelState();
}

class _HochwasserPanelState extends State<HochwasserPanel> {
  IncStore get s => widget.s;
  Timer? _uhr;

  @override
  void initState() {
    super.initState();
    _uhr = Timer.periodic(const Duration(seconds: 15), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _uhr?.cancel();
    super.dispose();
  }

  String _mit(String t, int n) => n == 0 ? tr(t) : '${tr(t)} $n';

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final reiter = [
          if (s.flutAn) ('flaeche', tr('Fläche')),
          if (s.pegelAn) ('pegel', _mit('Pegel', s.pegelpunkte.where((p) => p['warnung'] != null).length)),
          if (s.flutAn) ...[('sperren', _mit('Sperren', s.sperren.length)), ('gefahren', _mit('Gefahren', s.gefahrstellen.length))],
        ];
        final offen = reiter.any((r) => r.$1 == s.hwWahl.hw) ? s.hwWahl.hw : reiter.firstOrNull?.$1;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          PanelHead('Hochwasser', onClose: () => widget.map.openPanel(null)),
          HwReiter(reiter: reiter, offen: offen ?? '', onTap: (r) => setState(() => s.hwWahl.hw = r)),
          Expanded(
              child: switch (offen) {
            'flaeche' => FlaecheTeil(s: s, map: widget.map),
            'pegel' => PegelpunkteTeil(s: s, map: widget.map),
            'sperren' => SperrenTeil(s: s, map: widget.map),
            'gefahren' => GefahrenTeil(s: s, map: widget.map),
            _ => const Padding(padding: EdgeInsets.all(16), child: Mut('Kein laufender Einsatz.')),
          }),
        ]);
      });
}
