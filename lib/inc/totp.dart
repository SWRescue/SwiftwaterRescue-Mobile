// Zwei-Faktor-Anmeldung (Issue #284): Einrichten mit einer Authenticator-App (TOTP), Ausschalten, neue Wiederherstellungscodes.
// Gleiche Routen und Abläufe wie totpSetup/totpRec/totpOff in common.js: me/totp/setup (Passwort) → me/totp/enable (erster Code) → Wiederherstellungscodes.
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'ctx.dart';
import 'store.dart';
import 'util.dart';
import '../i18n.dart';

/// Abschnitt in der Profil-Karte «Konto»; me.totp {on, at, rec, allowed}, fehlt bei älteren Servern
List<Widget> totpSection(BuildContext context, IncStore s, J me, Widget Function(String) h5) {
  final t = me['totp'];
  if (s.demo || t is! Map) return [];
  final on = ji(t['on']) == 1, allowed = ji(t['allowed']) == 1;
  final txt = on
      ? 'Eingeschaltet${(jn(t['at']) ?? 0) > 0 ? ' seit ${fmtDate(jn(t['at'])!)}' : ''}, ${ji(t['rec']) ?? 0} Wiederherstellungscodes übrig'
      : allowed
          ? 'Ausgeschaltet'
          : 'Ausgeschaltet (Einrichten von der Verwaltung nicht freigegeben)';
  return [
    h5('Zwei-Faktor-Anmeldung'),
    Mut(txt),
    Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Wrap(spacing: 8, runSpacing: 6, children: [
          if (on) OutlinedButton(onPressed: () => _auth(context, s, false), child: const Text('Neue Wiederherstellungscodes')),
          if (on) OutlinedButton(onPressed: () => _auth(context, s, true), child: const Text('2FA ausschalten')),
          if (!on && allowed) OutlinedButton(onPressed: () => _setup(context, s), child: const Text('2FA einrichten')),
        ])),
  ];
}

List<String> _list(dynamic v) => v is List ? v.map((x) => '$x').toList() : <String>[];

String fmtDate(num ts) {
  final d = DateTime.fromMillisecondsSinceEpoch((ts * 1000).round());
  String p(int v) => v.toString().padLeft(2, '0');
  return '${p(d.day)}.${p(d.month)}.${d.year}';
}

/// Dialog mit Feldern, Fehlerzeile und einem Hauptknopf; run wirft bei Fehlern, dann bleibt er offen
Future<void> _dlg(BuildContext context, String title, List<Widget> Function(void Function(VoidCallback)) body, String ok, Future<void> Function() run) async {
  String? err;
  var busy = false;
  await showDialog<void>(
      context: context,
      builder: (d) => StatefulBuilder(
          builder: (d2, ss) => AlertDialog(
                  title: Text(title),
                  scrollable: true,
                  content: SizedBox(
                      width: 420,
                      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                        ...body(ss),
                        if (err != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(err!, style: const TextStyle(color: accRed))),
                      ])),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(d), child: const Text('Abbrechen')),
                    FilledButton(
                        onPressed: busy
                            ? null
                            : () async {
                                ss(() => (busy = true, err = null));
                                try {
                                  await run();
                                  if (d.mounted) Navigator.pop(d);
                                } catch (e) {
                                  ss(() => (busy = false, err = '$e'));
                                }
                              },
                        child: Text(ok)),
                  ])));
}

Future<void> _setup(BuildContext context, IncStore s) async {
  final p = TextEditingController();
  J? r;
  await _dlg(
      context,
      'Zwei-Faktor-Anmeldung einrichten',
      (_) => [
            const Mut('Nach dem Einrichten braucht die Anmeldung neben dem Passwort einen Code aus einer Authenticator-App (z. B. Google Authenticator, Microsoft Authenticator, 2FAS, Aegis, 1Password).'),
            TextField(controller: p, obscureText: true, autofocus: true, autofillHints: const [AutofillHints.password], decoration: InputDecoration(labelText: trn('Passwort zur Bestätigung'))),
          ],
      'Weiter',
      () async => r = jm(await s.api.call('me/totp/setup', body: {'password': p.text})));
  if (r == null || !context.mounted) return;
  final uri = js(r!['uri']), key = js(r!['secret']), c = TextEditingController();
  List<String>? codes;
  await _dlg(
      context,
      'Zwei-Faktor-Anmeldung einrichten',
      (_) => [
            const Mut('1. Den QR-Code mit der Authenticator-App scannen, auf diesem Gerät «In App öffnen» antippen oder den Schlüssel von Hand eingeben.'),
            const SizedBox(height: 8),
            Center(
                child: Container(
                    color: Colors.white,
                    padding: const EdgeInsets.all(8),
                    child: QrImageView(data: uri, size: 180, backgroundColor: Colors.white, errorCorrectionLevel: QrErrorCorrectLevel.M))),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 6, children: [
              OutlinedButton(
                  onPressed: () async {
                    if (!await launchUrl(Uri.parse(uri), mode: LaunchMode.externalApplication)) s.toast('Keine Authenticator-App gefunden', 'err');
                  },
                  child: const Text('In App öffnen')),
              OutlinedButton(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: key.replaceAll(' ', '')));
                    s.toast('Kopiert.');
                  },
                  child: const Text('Schlüssel kopieren')),
            ]),
            const SizedBox(height: 6),
            Mut('Schlüssel: $key'),
            TextField(
                controller: c,
                keyboardType: TextInputType.number,
                maxLength: 8,
                autofillHints: const [AutofillHints.oneTimeCode],
                decoration: InputDecoration(labelText: trn('2. Den angezeigten 6-stelligen Code eingeben'))),
          ],
      'Einschalten',
      () async => codes = _list(jm(await s.api.call('me/totp/enable', body: {'code': c.text.trim()}))['codes']));
  if (codes == null || !context.mounted) return;
  s.toast('Zwei-Faktor-Anmeldung eingeschaltet.');
  await s.reloadMe();
  if (context.mounted) await _codes(context, s, codes!);
}

/// rec: neue Wiederherstellungscodes (off false) bzw. ausschalten (off true), je mit Passwort und Code
Future<void> _auth(BuildContext context, IncStore s, bool off) async {
  final p = TextEditingController(), c = TextEditingController();
  List<String>? codes;
  await _dlg(
      context,
      off ? 'Zwei-Faktor-Anmeldung ausschalten' : 'Neue Wiederherstellungscodes',
      (_) => [
            Mut(off ? 'Danach genügt für die Anmeldung wieder das Passwort.' : 'Die bisherigen Wiederherstellungscodes werden ungültig.'),
            TextField(controller: p, obscureText: true, autofillHints: const [AutofillHints.password], decoration: InputDecoration(labelText: trn('Passwort'))),
            TextField(
                controller: c,
                maxLength: 20,
                autofillHints: const [AutofillHints.oneTimeCode],
                decoration: InputDecoration(labelText: trn('Code aus der Authenticator-App oder Wiederherstellungscode'))),
          ],
      off ? 'Ausschalten' : 'Erzeugen', () async {
    final r = jm(await s.api.call(off ? 'me/totp/disable' : 'me/totp/recovery', body: {'password': p.text, 'code': c.text.trim()}));
    if (!off) codes = _list(r['codes']);
  });
  await s.reloadMe();
  if (off && codes == null) {
    // nur nach erfolgreichem Ausschalten melden
    final t = s.me?['totp'];
    if (t is Map && ji(t['on']) == 0) s.toast('Zwei-Faktor-Anmeldung ausgeschaltet.');
  }
  if (codes != null && context.mounted) await _codes(context, s, codes!);
}

Future<void> _codes(BuildContext context, IncStore s, List<String> codes) => showDialog<void>(
    context: context,
    builder: (d) => AlertDialog(
            title: const Text('Wiederherstellungscodes'),
            scrollable: true,
            content: SizedBox(
                width: 420,
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Mut(
                      'Mit einem dieser Codes meldest du dich an, wenn du keinen Zugriff auf die Authenticator-App hast. Jeder Code gilt einmal. Bewahre sie sicher auf (z. B. ausgedruckt oder im Passwort-Manager). Sie werden nur jetzt angezeigt.'),
                  const SizedBox(height: 10),
                  SelectableText(codes.join('\n'), style: const TextStyle(fontFamily: 'monospace', fontSize: 16, height: 1.5)),
                ])),
            actions: [
              TextButton(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: codes.join('\n')));
                    s.toast('Kopiert.');
                  },
                  child: const Text('Kopieren')),
              FilledButton(onPressed: () => Navigator.pop(d), child: const Text('Fertig')),
            ]));
