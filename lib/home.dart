// Oberfläche: Kontenliste (mehrere Backends, je «aktiv» ein-/ausschaltbar), Anmeldung und Einstellungen.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/material.dart' as m show Text;
import 'package:flutter_background_service/flutter_background_service.dart';

import 'accounts.dart';
import 'api.dart';
import 'aufraeumen.dart';
import 'demo_ui.dart';
import 'einladung.dart';
import 'inc/web.dart' show webSpeicherLeeren;
import 'main.dart';
import 'monitor.dart';
import 'neu/api.dart';
import 'neu/bruecke.dart';
import 'neu/sitzung.dart';
import 'notify.dart';
import 'org.dart';
import 'push.dart';
import 'sounds.dart';
import 'service.dart';
import 'sys.dart';
import 'track.dart';
import 'umzug.dart';
import 'ungelesen.dart';
import 'version.dart';
import 'i18n.dart';

void snack(BuildContext c, String t) => ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(t), duration: const Duration(seconds: 3)));

Color? hexColor(String? s) {
  if (s == null) return null;
  final h = s.replaceFirst('#', '');
  final v = int.tryParse(h.length == 3 ? h.split('').map((c) => '$c$c').join() : h, radix: 16);
  return v == null || (h.length != 3 && h.length != 6) ? null : Color(0xFF000000 | v);
}

String _ago(int ms) {
  if (ms == 0) return 'noch nie';
  final d = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ms));
  if (d.inSeconds < 60) return 'vor ${d.inSeconds} s';
  if (d.inMinutes < 60) return 'vor ${d.inMinutes} min';
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  return 'um ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

/// Zeile «Standort» in der Kontenliste: Stand des Teilens im laufenden Einsatz (track.dart), (Text, Fehler?).
(String, bool)? _locText(LocStat? l, int? inc) {
  if (l == null || l.inc != inc) return ('Standort: noch nicht gesendet', false);
  if (l.off) return ('Standort: wird nicht geteilt${l.offWhy != null ? ' (${l.offWhy})' : ''}', false);
  final e = l.err;
  if (e != null && l.fails > 0) return ('Standort: Fehler: $e · zuletzt gesendet ${_ago(l.ok)}', true);
  return ('Standort: zuletzt gesendet ${_ago(l.ok)}', false);
}

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.onIntervalChanged});
  final VoidCallback onIntervalChanged;
  @override
  State<HomePage> createState() => _HomeState();
}

class _HomeState extends State<HomePage> {
  List<Account> _acc = [];
  Map<String, AccState> _st = {};
  Map<String, String> _push = {};
  Map<String, LocStat> _loc = {};
  final Map<String, Map> _ver = {}; // Version je Konto (Route version, ohne Anmeldung): Hinweis «Bitte App aktualisieren» (Issue #175)
  final Map<String, Map> _org = {}; // Organisation mit Logo je Konto (Route org, ohne Anmeldung, Issue #123)
  bool _newShown = false;
  Timer? _t;
  StreamSubscription? _sub;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
    _t = Timer.periodic(const Duration(seconds: 5), (_) => _load());
    if (Platform.isAndroid) _sub = FlutterBackgroundService().on('update').listen((_) => _load());
  }

  @override
  void dispose() {
    _t?.cancel();
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final l = await Accounts.load();
    final st = <String, AccState>{}, pu = <String, String>{}, lo = <String, LocStat>{};
    for (final a in l) {
      st[a.id] = await accState(a.id);
      pu[a.id] = await pushStatus(a);
      lo[a.id] = await locStat(a.id);
    }
    if (!mounted) return;
    setState(() {
      _acc = l;
      _st = st;
      _push = pu;
      _loc = lo;
      _loaded = true;
    });
    // Nur solange die Liste zu sehen ist; unter der Einsatz-App und im Hintergrund nicht
    if ((ModalRoute.of(context)?.isCurrent ?? false) && WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) unawaited(ungelesenLaden());
    if (!_newShown) {
      _newShown = true;
      _checkVersions();
      final a = l.where((x) => !x.loggedOut).firstOrNull;
      if (a != null) whatsNew(context, a.api); // nach einem App-Update einmal «Was ist neu»
    }
  }

  /// Version und Mindestversion jedes Servers (beim Start der Kontenliste und beim Aktualisieren)
  Future<void> _checkVersions() async {
    for (final a in _acc) {
      try {
        final v = await Api(a.base).call('version', timeout: const Duration(seconds: 10));
        _ver[a.id] = v;
      } catch (_) {}
      try {
        _org[a.id] = await Api(a.base).call('org', timeout: const Duration(seconds: 10)); // Logo der Organisation (Issue #123), ältere Server ohne Route
      } catch (_) {}
    }
    if (mounted) setState(() {});
  }

  Future<void> _refresh() async {
    await pollAll(track: Platform.isIOS); // Android: Standort teilt nur der Vordergrunddienst
    await syncService();
    await ungelesenLaden(abstand: Duration.zero);
    await _load();
    await _checkVersions();
  }

  Future<void> _changed() async {
    await syncService();
    await syncPush();
    await _load();
  }

  Future<void> _add() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const LoginPage()));
    await _changed();
  }

  Future<void> _remove(Account a) async {
    final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
              title: const Text('Konto entfernen?'),
              content: Text('${a.label} (${a.username}) wird von diesem Gerät entfernt und abgemeldet. Alarme dieses Backends kommen danach nicht mehr an.'),
              actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Abbrechen')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Entfernen'))],
            ));
    if (ok != true) return;
    await pushForget(a);
    if (!a.loggedOut) await a.api.logout();
    await Accounts.remove(a.id);
    await clearState(a.id);
    await forgetSnd(a.id);
    await clearLocStat(a.id);
    await kontoDatenLoeschen(a.id);
    await webSpeicherLeeren();
    await _changed();
  }

  Future<void> _rename(Account a) async {
    final c = TextEditingController(text: a.alias);
    final v = await showDialog<String>(
        context: context,
        builder: (d) => AlertDialog(
              title: const Text('Bezeichnung'),
              content: TextField(
                  controller: c,
                  autofocus: true,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(labelText: trn('Name in der Kontenliste'), hintText: trn(a.org.isNotEmpty ? a.org : hostPath(a.base)), helperText: trn('Leer = ${a.org.isNotEmpty ? 'Organisation' : 'Server-Adresse'}'), border: const OutlineInputBorder()),
                  onSubmitted: (t) => Navigator.pop(d, t)),
              actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Abbrechen')), FilledButton(onPressed: () => Navigator.pop(d, c.text), child: const Text('Speichern'))],
            ));
    if (v == null) return;
    await Accounts.update(a.id, (x) => x.alias = v.trim());
    await _changed();
  }

  Future<void> _relogin(Account a, {Umzugsziel? umzug}) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => LoginPage(relogin: a, umzug: umzug)));
    await _changed();
  }

  Future<void> _setActive(Account a, bool on) async {
    await Accounts.update(a.id, (x) => x.active = on);
    if (on) await pollOne(a..active = true);
    await _changed();
  }

  Widget _card(Account a) {
    final s = _st[a.id] ?? AccState({});
    final th = Theme.of(context);
    final rows = <Widget>[];
    final uz = umzugAus(_ver[a.id]?.cast<String, dynamic>()); // Übergangs-App (ADR 0012): Organisation ist auf den neuen Server umgezogen
    if (uz != null) {
      rows.add(Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(children: [
            Expanded(child: Text('Deine Organisation ist auf den neuen Server umgezogen. Stelle das Konto hier um.', style: TextStyle(fontWeight: FontWeight.w600, color: th.colorScheme.error))),
          ])));
      rows.add(Wrap(spacing: 8, children: [
        FilledButton.tonal(onPressed: () => _relogin(a, umzug: uz), child: const Text('Umstellen')),
        TextButton(onPressed: () => umzugOeffnen(uz), child: const Text('Im Browser öffnen')),
      ]));
    }
    if (a.loggedOut) {
      // Abgemeldet (Issue #179): deutlich markiert, mit den zwei sinnvollen Schritten direkt auf der Karte
      rows.add(Row(children: [
        Icon(Icons.lock_outline, size: 18, color: th.colorScheme.error),
        const SizedBox(width: 6),
        Expanded(child: Text('Abgemeldet: keine Alarme von diesem Backend', style: TextStyle(color: th.colorScheme.error, fontWeight: FontWeight.w600))),
      ]));
      rows.add(Wrap(spacing: 8, children: [
        FilledButton(onPressed: () => _relogin(a), child: const Text('Neu anmelden')),
        TextButton(onPressed: () => _remove(a), child: const Text('Entfernen')),
      ]));
    } else if (!a.active) {
      rows.add(Text('Nicht aktiv: keine Alarme von diesem Backend', style: TextStyle(color: th.hintColor)));
    } else {
      if (s.inc != null) {
        final c = hexColor(s.color) ?? Colors.red;
        rows.add(Row(children: [
          Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(4)),
              child: Text(s.kind.toUpperCase(), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12))),
          const SizedBox(width: 8),
          Expanded(child: Text(s.joined ? 'Angenommen' : (s.alarmed ? 'Alarm – noch nicht angenommen' : 'Laufender Einsatz'), style: const TextStyle(fontWeight: FontWeight.w600))),
        ]));
        if (s.title.isNotEmpty) rows.add(Padding(padding: const EdgeInsets.only(top: 4), child: Text(s.title, maxLines: 3, overflow: TextOverflow.ellipsis)));
      } else if (s.blocked) {
        rows.add(const Text('Laufender Einsatz ohne Aufgebot'));
      } else {
        rows.add(const Text('Kein Einsatz'));
      }
      rows.add(UngeleseneZeile(konto: a.id, tippen: () => openAccount(a.id, tag: 'benachrichtigungen')));
      rows.add(Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(s.err != null ? 'Fehler: ${s.err} · zuletzt erreicht ${_ago(s.at)}' : 'Abgefragt ${_ago(s.at)}',
              style: TextStyle(fontSize: 12, color: s.err != null ? th.colorScheme.error : th.hintColor))));
      final lt = s.joined ? _locText(_loc[a.id], s.inc) : null; // Standort im Einsatz (Issue #183)
      if (lt != null) rows.add(Text(lt.$1, style: TextStyle(fontSize: 12, color: lt.$2 ? th.colorScheme.error : th.hintColor)));
      final p = _push[a.id];
      final pt = switch (p) {
        'server' => 'Push: auf diesem Server nicht eingerichtet${Platform.isIOS ? ' – Alarme nur bei offener App' : ''}',
        'off' => Platform.isIOS ? 'Push: in dieser App nicht eingebaut (Firebase-Angaben fehlten beim Bauen) – Alarme nur bei offener App' : null,
        'pending' => 'Push: noch nicht angemeldet${pushIssue != null ? ' – $pushIssue' : ''}',
        _ => pushIssue != null ? 'Push: $pushIssue' : null,
      };
      if (pt != null) rows.add(Text(pt, style: TextStyle(fontSize: 12, color: p == 'server' ? th.hintColor : th.colorScheme.error)));
      final v = _ver[a.id], un = updateNote(v, v == null ? null : '${v['app_min'] ?? ''}');
      if (un != null) {
        rows.add(Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(children: [
              Expanded(child: Text(un, style: TextStyle(fontSize: 12, color: th.colorScheme.error))),
              TextButton(onPressed: openStore, child: const Text('Aktualisieren')),
            ])));
      }
    }
    return Card(
      key: ValueKey('konto-${a.id}'),
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      color: a.loggedOut ? th.colorScheme.errorContainer.withValues(alpha: 0.35) : null,
      shape: a.loggedOut ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: th.colorScheme.error, width: 1.5)) : null,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => a.loggedOut ? _relogin(a) : openAccount(a.id),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              if (orgLogoUrl(a.base, _org[a.id]) != null) Padding(padding: const EdgeInsets.only(right: 12), child: OrgLogo(a.base, _org[a.id], h: 44, maxW: 96)),
              Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(a.label, style: th.textTheme.titleMedium),
                Text('${a.name.isNotEmpty ? a.name : a.username} · ${a.alias.isNotEmpty && a.org.isNotEmpty ? '${a.org} · ' : ''}${hostPath(a.base)}', style: TextStyle(fontSize: 12, color: th.hintColor), overflow: TextOverflow.ellipsis),
              ])),
              Switch(value: a.active, onChanged: a.loggedOut ? null : (v) => _setActive(a, v)),
              PopupMenuButton<String>(
                onSelected: (v) async {
                  if (v == 'open') openAccount(a.id);
                  if (v == 'login') await _relogin(a);
                  if (v == 'rename') _rename(a);
                  if (v == 'remove') _remove(a);
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'open', child: Text('Öffnen')),
                  const PopupMenuItem(value: 'rename', child: Text('Umbenennen')),
                  const PopupMenuItem(value: 'login', child: Text('Neu anmelden')),
                  const PopupMenuItem(value: 'remove', child: Text('Entfernen')),
                ],
              ),
            ]),
            const SizedBox(height: 6),
            ...rows,
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Swiftwater Rescue'), actions: [
        IconButton(
            tooltip: trn('Einstellungen'),
            icon: const Icon(Icons.settings),
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => SettingsPage(onIntervalChanged: widget.onIntervalChanged)));
              await _load();
            }),
      ]),
      floatingActionButton: FloatingActionButton.extended(onPressed: _add, icon: const Icon(Icons.add), label: const Text('Backend hinzufügen')),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _refresh,
              child: _acc.isEmpty
                  ? ListView(padding: const EdgeInsets.all(24), children: const [
                      SizedBox(height: 60),
                      Icon(Icons.water, size: 64),
                      SizedBox(height: 16),
                      Text('Noch kein Backend', textAlign: TextAlign.center, style: TextStyle(fontSize: 20)),
                      SizedBox(height: 8),
                      Text('Melde dich mit «Backend hinzufügen» bei deiner Organisation an. Du kannst mehrere Backends hinzufügen und auf allen gleichzeitig aktiv sein.',
                          textAlign: TextAlign.center),
                      SizedBox(height: 24),
                      DemoCard(), // Demo-Modus ohne Konto (Issue #74)
                    ])
                  : ListView(padding: const EdgeInsets.only(top: 6, bottom: 96), children: [
                      ..._acc.map(_card),
                      const DemoCard(), // Demo-Modus (Issue #74)
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                            '${(Platform.isAndroid
                                ? 'Alarme kommen über Push. Ohne Push und während eines Einsatzes fragt die App die aktiven Konten im Hintergrund ab (Anzeige «Bereit für Alarme»).'
                                : 'Bei geschlossener App kommen Alarme nur über Push, sofern der Server ihn eingerichtet hat.')}'
                            '\nApp-Version $appVerLabel',
                            style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor),
                            textAlign: TextAlign.center),
                      ),
                    ]),
            ),
    );
  }
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key, this.relogin, this.einladung, this.umzug});
  final Account? relogin;

  /// Aus einem Einladungslink (Issue #179): Server und Organisation vorausgefüllt.
  final Einladung? einladung;

  /// Umzug auf den neuen Server (ADR 0012): Konto [relogin] wird dorthin umgestellt.
  final Umzugsziel? umzug;
  @override
  State<LoginPage> createState() => _LoginState();
}

class _LoginState extends State<LoginPage> {
  final _srv = TextEditingController(), _alias = TextEditingController(), _u = TextEditingController(), _p = TextEditingController(), _o = TextEditingController();
  bool _busy = false, _otp = false; // _otp: Server verlangt den Code der Zwei-Faktor-Anmeldung (Issue #284)
  String? _err;
  NeueApi? _neu; // neuer Server (ADR 0043): Anmeldung über die neue API
  String? _vorgang; // Vorgang der Zwei-Faktor-Anmeldung auf dem neuen Server
  String? _kennung, _orgName; // Organisation aus Einladung oder Umzug: nach der Anmeldung ohne Rückfrage gewählt

  @override
  void initState() {
    super.initState();
    final r = widget.relogin;
    if (r != null) {
      _srv.text = r.base;
      _u.text = r.username;
      _alias.text = r.alias;
    }
    final z = widget.umzug;
    if (z != null) _einladen(Einladung(normBase(z.url.toString()), z.mandant));
    final e = widget.einladung;
    if (e != null) _einladen(e);
  }

  /// Server und Organisation aus einer Einladung übernehmen und den Namen der Organisation nachladen.
  void _einladen(Einladung e) {
    _srv.text = e.base;
    _kennung = e.kennung.isEmpty ? null : e.kennung;
    _orgName = null;
    final k = _kennung;
    if (k == null || !baseErlaubt(e.base)) return;
    Sitzungen.neueApi(e.base).organisationsname(k).then((n) {
      if (mounted && _kennung == k && normBase(_srv.text) == e.base) setState(() => _orgName = n);
    }, onError: (_) {});
  }

  /// Eingabe im Feld «Server-Adresse»: Ein eingefügter Einladungslink wird zu Adresse und Organisation.
  void _srvGeaendert(String t) {
    final e = einladungAus(t);
    if (e != null) {
      _einladen(e);
    } else if (_kennung != null && widget.umzug == null) {
      _kennung = _orgName = null; // andere Adresse: die Organisation der Einladung gilt nicht mehr
    }
    setState(() {});
  }

  Future<void> _scannen() async {
    final e = await Navigator.push<Einladung>(context, MaterialPageRoute(builder: (_) => const EinladungScannen()));
    if (e != null && mounted) setState(() => _einladen(e));
  }

  Future<void> _go() async {
    final base = normBase(_srv.text), user = _u.text.trim();
    if (base.isEmpty || user.isEmpty || _p.text.isEmpty) {
      setState(() => _err = 'Bitte alle Felder ausfüllen.');
      return;
    }
    if (!baseErlaubt(base)) {
      setState(() => _err = 'Unverschlüsselte Adressen (http) sind nicht erlaubt. Bitte https verwenden.');
      return;
    }
    setState(() {
      _busy = true;
      _err = null;
    });
    try {
      final Api api;
      if (await istNeuerServer(base)) {
        final t = await _neuAnmelden(base, user);
        if (t == null) return;
        api = Api(base, t);
      } else {
        api = Api(base);
        await api.login(user, _p.text, '${Platform.isIOS ? 'iOS' : 'Android'}-App', otp: _otp ? _o.text.trim() : null);
      }
      final me = (await api.call('me'))['me'] as Map? ?? {};
      final l = await Accounts.load();
      // dasselbe Backend mit derselben Person ersetzen (z. B. neu anmelden)
      final old = widget.relogin ?? l.where((a) => a.base == base && a.username.toLowerCase() == user.toLowerCase()).firstOrNull;
      final org = '${me['org'] ?? ''}'.trim();
      final a = Account(
          id: old?.id ?? newId(),
          base: base,
          username: user,
          token: api.token!,
          name: '${me['name'] ?? ''}',
          org: org,
          alias: _alias.text.trim(),
          active: old?.active ?? true,
          added: old?.added ?? DateTime.now().millisecondsSinceEpoch,
          uid: (me['id'] as num?)?.toInt() ?? 0);
      if (old != null && old.base != base && !old.loggedOut) await pushForget(old); // Umzug: alter Server alarmiert nicht mehr
      if (old != null && old.token != a.token && !old.loggedOut) await old.api.logout();
      if (old != null && old.base != base) await clearState(old.id);
      await Accounts.put(a);
      await requestNotePerms();
      await syncService();
      await syncPush(force: true);
      if (!mounted) return;
      Navigator.pop(context);
      openAccount(a.id);
    } on ApiFehler catch (e) {
      setState(() => _err = _neuFehler(e));
    } on ApiError catch (e) {
      setState(() {
        _err = e.message;
        if (e.data?['otp'] != null) {
          _otp = true;
          _o.clear();
        }
      });
    } catch (e) {
      setState(() => _err = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Anmeldung auf einem neuen Server: Passwort, bei Bedarf Zwei-Faktor-Code, dann die Organisation (Mandant).
  /// Ergebnis ist das Feld token des Kontos («neu:…»); null = Eingabe nötig (Code oder Abbruch der Wahl).
  Future<String?> _neuAnmelden(String base, String user) async {
    var api = _neu;
    if (api == null || api.basis.toString() != base || _vorgang == null) {
      api = _neu = Sitzungen.neueApi(base);
      final a = await api.anmelden(user, _p.text, geraet: '${Platform.isIOS ? 'iOS' : 'Android'}-App', appVersion: appVerHeader);
      if (a.brauchtCode) {
        setState(() {
          _vorgang = a.zweiFaktorVorgang;
          _otp = true;
          _o.clear();
          _err = 'Bitte den Code aus der Authenticator-App eingeben.';
        });
        return null;
      }
    } else {
      await api.zweiFaktor(_vorgang!, _o.text.trim());
      _vorgang = null;
    }
    final ich = await api.ich();
    final l = ich.waehlbar;
    if (l.isEmpty) {
      await api.abmelden();
      throw ApiError(ich.organisationen.isEmpty ? 'Dieses Konto gehört zu keiner Organisation.' : 'Für diese Organisation ist die Zwei-Faktor-Anmeldung Pflicht. Bitte zuerst in der Web-App einrichten.');
    }
    var org = l.first;
    final k = l.where((o) => o.kennung == _kennung).firstOrNull; // Organisation aus Einladung oder Umzug
    if (k != null) {
      org = k;
    } else if (l.length > 1) {
      if (!mounted) return null;
      final w = await showDialog<MeineOrganisation>(
          context: context,
          builder: (d) => SimpleDialog(title: const Text('Organisation wählen'), children: [
                for (final o in l) SimpleDialogOption(onPressed: () => Navigator.pop(d, o), child: m.Text(o.name)),
              ]));
      if (w == null) {
        await api.abmelden();
        return null;
      }
      org = w;
    }
    return NeuToken(org.kennung, api.tokens!).text;
  }

  String _neuFehler(ApiFehler e) => switch (e.code) {
        'anmeldung.fehlgeschlagen' => 'Benutzername oder Passwort falsch',
        'anmeldung.gesperrt' => 'Das Konto ist vorübergehend gesperrt. Bitte später erneut versuchen.',
        'zwei_faktor.code_falsch' => 'Der Code stimmt nicht.',
        'zwei_faktor.vorgang_abgelaufen' => 'Die Anmeldung ist abgelaufen. Bitte erneut anmelden.',
        _ => e.status == 0 ? 'Keine Verbindung zum Server' : (e.titel ?? 'Anmeldung fehlgeschlagen (${e.code})'),
      };

  String? _srvHinweis() {
    final h = baseHost(normBase(_srv.text));
    if (h == null) return null;
    final ziel = tr('Die Anmeldung geht an $h');
    final o = _orgName ?? _kennung;
    return o == null ? ziel : '$ziel\n${tr('Organisation: $o')}';
  }

  @override
  Widget build(BuildContext context) {
    final re = widget.relogin != null;
    return Scaffold(
      appBar: AppBar(title: Text(widget.umzug != null ? 'Auf neuen Server umstellen' : (re ? 'Neu anmelden' : 'Backend hinzufügen'))),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(20), children: [
          TextField(
              controller: _srv,
              enabled: !re && widget.umzug == null,
              keyboardType: TextInputType.url,
              autocorrect: false,
              onChanged: _srvGeaendert,
              // Ziel der Anmeldung zeigen: Dorthin geht das Passwort; dazu die Organisation aus der Einladung
              decoration: InputDecoration(
                  labelText: trn('Server-Adresse'),
                  hintText: trn('z. B. https://example.ch/swiftwater/'),
                  helperText: _srvHinweis(),
                  helperMaxLines: 2,
                  suffixIcon: re || widget.umzug != null ? null : IconButton(tooltip: trn('Einladung scannen'), icon: const Icon(Icons.qr_code_scanner), onPressed: _busy ? null : _scannen),
                  border: const OutlineInputBorder())),
          const SizedBox(height: 12),
          TextField(
              controller: _alias,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(labelText: trn('Bezeichnung (optional)'), hintText: trn('z. B. SLRG Bern'), helperText: trn('Name in der Kontenliste, leer = Organisation des Servers'), border: OutlineInputBorder())),
          const SizedBox(height: 12),
          TextField(controller: _u, autocorrect: false, decoration: InputDecoration(labelText: trn('Benutzername'), border: OutlineInputBorder()), autofillHints: const [AutofillHints.username]),
          const SizedBox(height: 12),
          TextField(
              controller: _p,
              obscureText: true,
              decoration: InputDecoration(labelText: trn('Passwort'), border: OutlineInputBorder()),
              autofillHints: const [AutofillHints.password],
              onSubmitted: (_) => _go()),
          if (_otp) ...[
            const SizedBox(height: 12),
            TextField(
                controller: _o,
                autofocus: true,
                autocorrect: false,
                keyboardType: TextInputType.visiblePassword,
                maxLength: 20,
                decoration: InputDecoration(labelText: trn('Code aus der Authenticator-App'), helperText: trn('Oder einer der Wiederherstellungscodes'), border: OutlineInputBorder()),
                autofillHints: const [AutofillHints.oneTimeCode],
                onSubmitted: (_) => _go()),
          ],
          if (_err != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_err!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
          const SizedBox(height: 20),
          FilledButton(onPressed: _busy ? null : _go, child: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Anmelden')),
          const SizedBox(height: 16),
          Text(
              widget.umzug != null
                  ? 'Deine Organisation arbeitet neu auf diesem Server. Der Benutzername kann dort anders lauten als bisher. Nach der Umstellung kommen die Alarme vom neuen Server.'
                  : 'Die Adresse ist dieselbe wie die der Web-App deiner Organisation. Statt sie einzutippen, kannst du den QR-Code aus «Mit der App verbinden» in der Web-App scannen oder den Einladungslink einfügen. Die App erhält eine eigene Anmeldung; der Browser und andere Geräte bleiben angemeldet.',
              style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
        ]),
      ),
    );
  }
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.onIntervalChanged});
  final VoidCallback onIntervalChanged;
  @override
  State<SettingsPage> createState() => _SettingsState();
}

class _SettingsState extends State<SettingsPage> with WidgetsBindingObserver {
  int _iv = 15;
  bool? _bat, _dnd;
  bool _always = false, _running = false;
  int? _loc;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _load(); // zurück aus den Systemeinstellungen
  }

  Future<void> _load() async {
    final iv = await pollInterval(), bat = await batteryExempt(), dnd = await hasDndAccess(), loc = await locLevel();
    final alw = await serviceAlways(), run = Platform.isAndroid && await service.isRunning();
    if (mounted) {
      setState(() {
        _always = alw;
        _running = run;
        _iv = iv;
        _bat = bat;
        _dnd = dnd;
        _loc = loc;
      });
    }
  }

  Widget _state(bool? ok) => ok == null ? const SizedBox() : Icon(ok ? Icons.check_circle : Icons.warning_amber, color: ok ? Colors.green : Colors.orange);

  @override
  Widget build(BuildContext context) {
    final hint = TextStyle(fontSize: 12, color: Theme.of(context).hintColor);
    return Scaffold(
      appBar: AppBar(title: const Text('Einstellungen')),
      body: ListView(children: [
        ListTile(
          title: const Text('Sprache'),
          subtitle: Text(tr('Gilt für die App und die Meldungen aller Konten.'), style: hint),
          trailing: DropdownButton<String>(
              value: langs.containsKey(I18n.chosen) ? I18n.chosen : '',
              items: [
                DropdownMenuItem(value: '', child: Text('🌐 ${tr('Automatisch')}')),
                ...langs.entries.map((e) => DropdownMenuItem(value: e.key, child: m.Text(e.value))),
              ],
              onChanged: (v) => langSet(v ?? '')),
        ),
        const Divider(),
        ListTile(
          title: const Text('Abfrage-Intervall'),
          subtitle: Text(Platform.isAndroid
              ? 'So oft fragt die App alle aktiven Backends im Hintergrund ab; im Einsatz höchstens alle 15 s, bei tiefem Akku seltener.'
              : 'So oft fragt die App bei offener App ab; im Einsatz höchstens alle 15 s, bei tiefem Akku seltener.'),
          trailing: DropdownButton<int>(
              value: intervals.contains(_iv) ? _iv : 15,
              items: intervals.map((s) => DropdownMenuItem(value: s, child: Text('$s s'))).toList(),
              onChanged: (v) async {
                if (v == null) return;
                await prefs.setInt('interval', v);
                setState(() => _iv = v);
                if (Platform.isAndroid) service.invoke('interval');
                widget.onIntervalChanged();
              }),
        ),
        const Divider(),
        ListTile(
            leading: const Icon(Icons.notifications_active),
            title: const Text('Benachrichtigungen erlauben'),
            subtitle: const Text('Alarme, Nachrichten und Einsatzende'),
            onTap: () async {
              final ok = await requestNotePerms();
              if (!ok) await openAppSettings();
              _load();
            }),
        if (Platform.isAndroid) ...[
          // Issue #179: Der Dienst (mit der dauerhaften Meldung «Bereit für Alarme») läuft nur noch, wenn er nötig ist
          SwitchListTile(
              secondary: const Icon(Icons.sync),
              value: _always,
              title: const Text('Immer im Hintergrund abfragen'),
              subtitle: Text('Aus: Mit Push kommen Alarme ohne dauerhafte Meldung; abgefragt wird im Hintergrund nur ohne Push und während eines Einsatzes. '
                  'Ein: zusätzlich dauernd, mit der Meldung «Bereit für Alarme» (für Geräte, die Push zurückhalten). ${_running ? 'Läuft gerade.' : 'Läuft gerade nicht.'}'),
              isThreeLine: true,
              onChanged: (v) async {
                await prefs.setBool('svc_always', v);
                await syncService();
                _load();
              }),
          ListTile(
              leading: const Icon(Icons.do_not_disturb_on),
              title: const Text('«Nicht stören» umgehen'),
              subtitle: const Text('Damit kritische Alarme auch bei «Nicht stören» klingeln'),
              trailing: _state(_dnd),
              onTap: () async {
                await requestDndAccess();
                await refreshChannels();
                _load();
              }),
          ListTile(
              leading: const Icon(Icons.battery_alert),
              title: const Text('Akku-Optimierung ausnehmen'),
              subtitle: const Text('Sonst kann Android die Abfrage im Hintergrund anhalten'),
              trailing: _state(_bat),
              onTap: () async {
                await requestBatteryExempt();
                _load();
              }),
        ],
        ListTile(
            leading: const Icon(Icons.location_on),
            title: const Text('Standort «Immer zulassen»'),
            subtitle: Text(_loc == null
                ? 'Für die Standortfreigabe im Einsatz'
                : _loc == locAlways
                    ? 'Immer: Im Einsatz wird der Standort auch bei gesperrtem Bildschirm geteilt'
                    : _loc == locInUse
                        ? 'Nur während der Nutzung: Bei gesperrtem Bildschirm sieht die Einsatzleitung deinen Standort nicht. Antippen und «Immer zulassen» wählen.'
                        : 'Nicht erlaubt: Die Standortfreigabe im Einsatz funktioniert nicht. Antippen zum Erlauben.'),
            isThreeLine: _loc != null && _loc != locAlways,
            trailing: _loc == null ? null : Icon(_loc == locAlways ? Icons.check_circle : Icons.warning_amber, color: _loc == locAlways ? Colors.green : Colors.orange),
            onTap: () async {
              final l = await requestLocation();
              if (l == locInUse) {
                await requestBackgroundLocation();
              } else if (l == locNone) {
                await openAppSettings(); // schon abgelehnt: nur noch über die Einstellungen
              }
              await syncService(); // Dienst mit Typ location neu starten, sobald «Immer» erlaubt ist
              _load();
            }),
        ListTile(leading: const Icon(Icons.app_settings_alt), title: const Text('Systemeinstellungen der App'), onTap: openAppSettings),
        ListTile(
            leading: const Icon(Icons.new_releases_outlined),
            title: const Text('Was ist neu'),
            subtitle: Text('Version $appVerLabel'),
            onTap: () async {
              // Release Notes vom Server des ersten Kontos (Route changes, Issue #175)
              final l = (await Accounts.load()).where((a) => !a.loggedOut).toList();
              if (!context.mounted) return;
              if (l.isEmpty) {
                snack(context, 'Zuerst ein Backend hinzufügen');
                return;
              }
              await showChanges(context, l.first.api);
            }),
        const Divider(),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
              'Push: ${pushBuilt ? 'in dieser App eingebaut, aktiv auf allen Backends, die ihn eingerichtet haben' : 'in dieser App nicht eingebaut'}.\n'
              '${Platform.isIOS ? 'iOS erlaubt keine Abfrage im Hintergrund: Bei geschlossener App kommen Alarme nur über Push. Kritische Alarme umgehen «Nicht stören» nur mit der Berechtigung für kritische Hinweise.' : 'Die App fragt alle aktiven Backends in einem Vordergrunddienst ab, auch bei geschlossener App und nach einem Neustart.'}\n\n'
              'Version $appVerLabel',
              style: hint),
        ),
      ]),
    );
  }
}
