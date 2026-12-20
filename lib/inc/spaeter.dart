// «Komme später» (Issue #180): Wahl der Minuten im Alarm-Vollbild und im Menü.
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart' show FilteringTextInputFormatter;

import '../i18n.dart';
import 'ctx.dart';

/// Blatt «Komme später» (Issue #180): feste Stufen als grosse Tasten, darunter freie Minuten bis [max] (0 = keine freie Eingabe).
/// Gibt die Minuten zurück.
class SpaeterBlatt extends StatefulWidget {
  const SpaeterBlatt({super.key, required this.steps, required this.max});
  final List<int> steps;
  final int max;
  @override
  State<SpaeterBlatt> createState() => SpaeterBlattState();
}

class SpaeterBlattState extends State<SpaeterBlatt> {
  final _frei = TextEditingController();
  String? _fehler;

  @override
  void dispose() {
    _frei.dispose();
    super.dispose();
  }

  void _ok() {
    final m = int.tryParse(_frei.text.trim());
    if (m == null || m < 1 || m > widget.max) {
      setState(() => _fehler = tr('1 bis ${widget.max} Minuten'));
      return;
    }
    Navigator.pop(context, m);
  }

  @override
  Widget build(BuildContext context) => SafeArea(
      child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Komme später', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            const Mut('Ungefähr in wie vielen Minuten bist du da? Die Einsatzleitung sieht die Zeit.'),
            const SizedBox(height: 12),
            Wrap(spacing: 10, runSpacing: 10, children: [
              for (final m in widget.steps)
                SizedBox(
                    width: 110,
                    height: 64,
                    child: FilledButton(key: Key('spaeter-$m'), onPressed: () => Navigator.pop(context, m), child: Text('$m min', style: const TextStyle(fontSize: 20)))),
            ]),
            if (widget.max > 0) ...[
              const SizedBox(height: 16),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                    child: TextField(
                        key: const Key('spaeter-frei'),
                        controller: _frei,
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        style: const TextStyle(fontSize: 18),
                        decoration: InputDecoration(labelText: tr('Andere Anzahl Minuten'), errorText: _fehler),
                        onSubmitted: (_) => _ok())),
                const SizedBox(width: 10),
                SizedBox(height: 56, child: FilledButton(onPressed: _ok, child: const Text('OK'))),
              ]),
            ],
          ])));
}
