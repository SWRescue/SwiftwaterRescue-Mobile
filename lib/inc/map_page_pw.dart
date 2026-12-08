// Native Einsatz-App: Passwort ändern beim ersten Anmelden (_MustChange). Teil von map_page.dart.
part of 'map_page.dart';

/// Erst ein eigenes Passwort setzen (must_change, serverseitig erzwungen)
class _MustChange extends StatefulWidget {
  const _MustChange({required this.s, required this.onLogout});
  final IncStore s;
  final Future<void> Function() onLogout;
  @override
  State<_MustChange> createState() => _MustChangeState();
}

class _MustChangeState extends State<_MustChange> {
  final _old = TextEditingController(), _n1 = TextEditingController(), _n2 = TextEditingController();
  bool _busy = false;

  Future<void> _save() async {
    if (_n1.text.isEmpty || _n1.text != _n2.text) {
      widget.s.toast('Die neuen Passwörter stimmen nicht überein', 'err');
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.s.api.call('me/password', body: {'old': _old.text, 'new': _n1.text});
      widget.s.mustChange = false;
      widget.s.toast('Passwort geändert');
      await widget.s.boot();
    } catch (e) {
      widget.s.fail(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Eigenes Passwort setzen')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(widget.s.pwWeak ? 'Dein Passwort erfüllt die Mindestanforderungen nicht mehr. Bitte vergib jetzt ein neues Passwort.' : 'Bitte setze zuerst ein eigenes Passwort.'),
        for (final t in widget.s.pwRules) Text('• ${trn(t)}'),
        TextField(controller: _old, obscureText: true, decoration: InputDecoration(labelText: trn('Aktuelles Passwort'))),
        TextField(controller: _n1, obscureText: true, decoration: InputDecoration(labelText: trn('Neues Passwort'))),
        TextField(controller: _n2, obscureText: true, decoration: InputDecoration(labelText: trn('Neues Passwort wiederholen'))),
        const SizedBox(height: 16),
        FilledButton(onPressed: _busy ? null : _save, child: const Text('Speichern')),
        TextButton(onPressed: widget.onLogout, child: const Text('Abmelden')),
      ]));
}
