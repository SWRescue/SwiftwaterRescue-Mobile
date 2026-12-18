// Schutz bei gesperrtem Gerät (Android): Die App erscheint für den Vollbild-Alarm über dem Sperrbildschirm. Ohne diesen
// Schutz wären danach auch Karte, Nachrichten, Personen und Verwaltung ohne Entsperren bedienbar. Solange das Gerät
// gesperrt ist, zeigt die App deshalb nur den Alarm; alles andere verlangt das Entsperren.
import 'dart:async';

import 'package:flutter/material.dart' hide Text;

import 'i18n.dart';
import 'sys.dart';

/// Anzahl sichtbarer Alarme im Vollbild (AlarmMarke): Solange einer offen ist, bleibt die App auch gesperrt sichtbar.
final ValueNotifier<int> alarmSichtbar = ValueNotifier(0);

/// Steht im Baum, solange ein Alarm im Vollbild gezeigt wird.
class AlarmMarke extends StatefulWidget {
  const AlarmMarke({super.key});
  @override
  State<AlarmMarke> createState() => _AlarmMarkeState();
}

class _AlarmMarkeState extends State<AlarmMarke> {
  @override
  void initState() {
    super.initState();
    scheduleMicrotask(() => alarmSichtbar.value++);
  }

  @override
  void dispose() {
    scheduleMicrotask(() => alarmSichtbar.value--);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// Muss der Inhalt verdeckt werden? Gesperrt und kein Alarm offen.
bool sperreVerdeckt({required bool gesperrt, required int alarme}) => gesperrt && alarme <= 0;

/// Verdeckt die App, solange das Gerät gesperrt ist und kein Alarm gezeigt wird.
class Sperrschutz extends StatefulWidget {
  const Sperrschutz({super.key, required this.child, this.gesperrt = geraetGesperrt, this.entsperren = geraetEntsperren});
  final Widget child;
  final Future<bool> Function() gesperrt;
  final Future<void> Function() entsperren;
  @override
  State<Sperrschutz> createState() => _SperrschutzState();
}

class _SperrschutzState extends State<Sperrschutz> with WidgetsBindingObserver {
  bool _gesperrt = false;
  Timer? _t;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pruefen();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _t?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _pruefen();
  }

  Future<void> _pruefen() async {
    final g = await widget.gesperrt();
    if (!mounted) return;
    // gesperrt: regelmässig nachsehen, bis das Gerät entsperrt ist
    _t?.cancel();
    _t = g ? Timer(const Duration(seconds: 2), _pruefen) : null;
    if (g != _gesperrt) setState(() => _gesperrt = g);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
        valueListenable: alarmSichtbar,
        builder: (context, alarme, _) {
          final zu = sperreVerdeckt(gesperrt: _gesperrt, alarme: alarme);
          return Stack(children: [
            // verdeckt: weder sichtbar noch bedienbar, auch nicht für Bedienungshilfen
            ExcludeSemantics(excluding: zu, child: IgnorePointer(ignoring: zu, child: widget.child)),
            if (zu)
              Positioned.fill(
                  child: Material(
                      color: const Color(0xFF0B3A5B),
                      child: SafeArea(
                          child: Center(
                              child: Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                                    const Icon(Icons.lock_outline, color: Colors.white, size: 56),
                                    const SizedBox(height: 16),
                                    Text('Gerät gesperrt', style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w600)),
                                    const SizedBox(height: 8),
                                    Text('Entsperre das Gerät, um die App zu verwenden. Alarme erscheinen weiterhin.', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)),
                                    const SizedBox(height: 20),
                                    FilledButton(
                                        onPressed: () async {
                                          await widget.entsperren();
                                          await _pruefen();
                                        },
                                        child: const Text('Entsperren')),
                                  ])))))),
          ]);
        });
  }
}
