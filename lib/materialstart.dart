// Material aus einem NFC-Tag oder dem Link «In der App öffnen» der Web-App: das passende Konto finden und die Seite öffnen. Die App fragt
// nur Server an, für die es ein Konto gibt; ein fremder Tag zeigt nur den Namen des Servers. Im Einsatz fragt sie zuerst, ein Alarm hat Vorrang.
import 'package:flutter/material.dart' hide Text;
import 'package:sw_sys/sw_sys.dart';

import 'accounts.dart';
import 'api.dart' show hostPath;
import 'home.dart';
import 'i18n.dart';
import 'inc/map_page.dart';
import 'inc/store.dart';
import 'main.dart';
import 'materiallink.dart';
import 'neu/ausbildungsmangel.dart' show trMit;
import 'nfc.dart' show NfcRunde;

/// Adresse abholen, mit der das System die App geöffnet hat; null, wenn keine wartet
Future<MaterialLink?> materialAbholen() async {
  try {
    return materialLinkAusApp(await swMaterial.invokeMethod<String>('holen'));
  } catch (_) {
    return null;
  }
}

/// Laufende App: Tag angetippt oder Link geöffnet
void materialHoeren() => swMaterial.setMethodCallHandler((c) async {
      if (c.method != 'da') return;
      final l = await materialAbholen();
      if (l != null && !NfcRunde.eben(l.adresse)) await openMaterial(l);
    });

Future<bool> _frage(String titel, String text, String ja) async {
  final c = navKey.currentContext;
  if (c == null) return false;
  return await showDialog<bool>(
          context: c,
          builder: (d) => AlertDialog(title: Text(titel), content: Text(text), actions: [
                TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Abbrechen')),
                FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(ja)),
              ])) ==
      true;
}

Future<void> _keinKonto(MaterialLink l) async {
  final c = navKey.currentContext;
  if (c == null) return;
  await showDialog<void>(
      context: c,
      builder: (d) => AlertDialog(
              title: const Text('Kein Konto für dieses Material'),
              content: Text(trMit(
                  'Es gehört zu einer Organisation, mit der du nicht verbunden bist:\n\n{0}\n\nDie App hat den Server nicht angefragt. Brauchst du Zugang, frag deine Organisation nach dem Einladungslink.',
                  [hostPath(l.base)])),
              actions: [FilledButton(onPressed: () => Navigator.pop(d), child: const Text('Schliessen'))]));
}

Future<Account?> _konto(List<Account> l) async {
  if (l.length == 1) return l.single;
  final c = navKey.currentContext;
  if (c == null) return null;
  return showDialog<Account>(
      context: c,
      builder: (d) => SimpleDialog(title: const Text('Mit welchem Konto öffnen?'), children: [
            for (final a in l) SimpleDialogOption(onPressed: () => Navigator.pop(d, a), child: Text('${a.name.isEmpty ? a.username : a.name} · ${a.label}')),
          ]));
}

Future<void> openMaterial(MaterialLink l) async {
  final s = IncPage.offen;
  if (s != null && (s.alarm != null || s.rzVollbild)) return; // der Alarm bleibt im Vordergrund
  final k = kontenZu(l, await Accounts.load());
  if (k.angemeldet.isEmpty && k.abgemeldet.isEmpty) return _keinKonto(l);
  var a = await _konto(k.angemeldet.isNotEmpty ? k.angemeldet : k.abgemeldet);
  if (a == null) return;
  // Im Einsatz eines anderen Kontos: nicht von selbst wechseln. Im eigenen fragt die Einsatz-App (IncPage.materialReq).
  final offen = IncPage.offen;
  if (offen != null && IncPage.openId != a.id && offen.inc != null && offen.joined) {
    if (!await _frage('Material öffnen?', 'Du bist im Einsatz. Das Material gehört zu einem anderen Konto. Der Einsatz läuft weiter.', 'Material öffnen')) return;
  }
  if (a.loggedOut) {
    final text = trMit('Dein Konto «{0}» ist abgemeldet ({1}). Nach der Anmeldung öffnet sich das Material.', [a.username, a.label]);
    if (!await _frage('Zuerst anmelden', text, 'Anmelden')) return;
    final id = a.id;
    // Die Anmeldung öffnet danach selbst die Einsatz-App
    await navKey.currentState?.push(MaterialPageRoute(builder: (_) => LoginPage(relogin: a)));
    a = (await Accounts.load()).where((x) => x.id == id).firstOrNull;
    if (a == null || a.loggedOut) return;
    if (kontenZu(l, [a]).angemeldet.isEmpty) return _keinKonto(l); // andere Organisation am selben Server
    IncPage.materialReq.value = (id, l);
    return;
  }
  IncPage.materialReq.value = (a.id, l);
  await openAccount(a.id);
}
