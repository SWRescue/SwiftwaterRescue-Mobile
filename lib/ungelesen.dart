// Ungelesene Benachrichtigungen je Konto (SWRescue/SwiftwaterRescue#421): Beim Kontowechsel ist zu sehen, in welcher anderen Organisation
// etwas wartet. Nur Zahlen, im Arbeitsspeicher. Abgefragt wird nur, solange das Menü ohne Einsatz oder die Kontenliste zu sehen ist.
import 'package:flutter/material.dart' hide Text;

import 'accounts.dart';
import 'api.dart';
import 'i18n.dart';

/// Anzahl je Konto-ID; ein Konto ohne Eintrag ist unbekannt oder auf einem Server ohne Glocke
final ungelesenJeKonto = ValueNotifier<Map<String, int>>(const {});

void ungelesenSetzen(String konto, int? n) {
  if (ungelesenJeKonto.value[konto] == n) return;
  final m = {...ungelesenJeKonto.value}..remove(konto);
  ungelesenJeKonto.value = n == null ? m : {...m, konto: n};
}

/// Wartet in einem anderen Konto etwas?
bool ungelesenAnderswo(String konto) => ungelesenJeKonto.value.entries.any((e) => e.key != konto && e.value > 0);

DateTime? _zuletzt;

/// Alle aktiven Konten gleichzeitig fragen, höchstens einmal je [abstand]. Ohne Netz bleibt der letzte Stand eines Kontos.
/// ohne: Konto, dessen Anzahl die offene Einsatz-App selbst führt
Future<void> ungelesenLaden({String? ohne, Duration abstand = const Duration(minutes: 1), Future<List<Account>> Function() konten = Accounts.load}) async {
  final jetzt = DateTime.now(), z = _zuletzt;
  if (z != null && jetzt.difference(z).abs() < abstand) return;
  _zuletzt = jetzt;
  final l = (await konten()).where((a) => a.active && !a.loggedOut && a.api.neu).toList(), ids = {for (final a in l) a.id, ?ohne};
  for (final id in ungelesenJeKonto.value.keys.where((id) => !ids.contains(id)).toList()) {
    ungelesenSetzen(id, null); // entfernt, abgemeldet oder nicht mehr aktiv
  }
  await Future.wait([for (final a in l) if (a.id != ohne) _fragen(a)]);
}

Future<void> _fragen(Account a) async {
  try {
    final n = (await a.api.call('hinweise', query: {'anzahl': '0'}, timeout: const Duration(seconds: 10)))['ungelesen'];
    ungelesenSetzen(a.id, n is num ? n.toInt() : null);
  } on ApiError catch (e) {
    if (e.status == 404 || e.status == 501) ungelesenSetzen(a.id, null); // älterer Server
  } catch (_) {}
}

/// Zeile auf der Karte eines Kontos in der Kontenliste; ohne Ungelesene steht hier nichts
class UngeleseneZeile extends StatelessWidget {
  const UngeleseneZeile({super.key, required this.konto, required this.tippen});
  final String konto;
  final VoidCallback tippen;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
      valueListenable: ungelesenJeKonto,
      builder: (_, m, _) {
        final n = m[konto] ?? 0;
        return n == 0
            ? const SizedBox.shrink()
            : Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                    style: TextButton.styleFrom(padding: EdgeInsets.zero), onPressed: tippen, icon: const Icon(Icons.notifications, size: 18), label: Text('Benachrichtigungen, $n ungelesen')));
      });
}
