// Swiftwater Rescue – native App (Issue #108) für mehrere Backends:
// Kontenliste (home.dart), Anmeldung, native Einsatz-App (inc/map_page.dart, ohne WebView), Einstellungen; Alarme über monitor.dart, service.dart und push.dart.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'home.dart';
import 'monitor.dart';
import 'note_aktion.dart';
import 'notify.dart';
import 'push.dart';
import 'service.dart';
import 'sounds.dart';
import 'sys.dart';
import 'inc/map_page.dart';
import 'inc/store.dart' show IncStore;
import 'materialstart.dart';
import 'accounts.dart';
import 'auto/auto_stand.dart';
import 'auto/carplay.dart';
import 'sperre.dart';
import 'beacon.dart';
import 'demo.dart';
import 'demo_szenario.dart' show szenarienLaden;
import 'demo_ui.dart' show demoSource;
import 'disp.dart';
import 'api.dart';
import 'i18n.dart';
import 'inc/ctx.dart' show confirmDlg;
import 'inc/raenge.dart' show rangFrageText;
import 'neu/ausbildungsmangel.dart';
import 'neu/rangfrage.dart';

final navKey = GlobalKey<NavigatorState>();

/// Einsatz-App eines Kontos öffnen (aus der Liste, nach dem Antippen einer Meldung oder einer Push-Nachricht).
/// focus: aus einer Meldung geöffnet, die Einsatz-App zeigt das Einsatzgebiet (IncPage.focusReq).
/// tag: Schlüssel der Meldung; bei einem Alarm (`i:<Einsatz>`) zeigt die Einsatz-App diesen Einsatz (parallele Einsätze, Issue #167),
/// bei einer Verfügbarkeitsanfrage die Antwortseite (IncPage.anfragenReq), bei einer Vorwarnung die laufenden Vorwarnungen (IncPage.vorwarnReq),
/// bei einer Schicht «Meine Schichten» (IncPage.schichtReq), bei einer Reservation die eigenen Reservationen (IncPage.reservationReq),
/// bei einer Mitteilung der Organisation «Mitteilungen» (IncPage.mitteilungReq), bei einer Massnahme «Meine Massnahmen» (IncPage.massnahmeReq),
/// bei einer Terminumfrage «Offene Terminumfragen» (IncPage.umfrageReq), bei einer Stellvertretung deren Seite (IncPage.stellvertretungReq),
/// bei einem Hinweis der Nachsorge «Unterstützung» (IncPage.unterstuetzungReq), bei deren Anfrage die eigenen Einsätze (IncPage.nachsorgeReq).
Future<void> openAccount(String id, {bool focus = false, String? tag}) async {
  if (id == demoId) return openDemo(); // Meldung aus dem Demo-Modus angetippt (Issue #74)
  final l = await Accounts.load();
  final a = l.where((x) => x.id == id).firstOrNull;
  final nav = navKey.currentState;
  if (a == null || nav == null) return;
  if (a.loggedOut) {
    nav.push(MaterialPageRoute(builder: (_) => LoginPage(relogin: a)));
    return;
  }
  final ii = int.tryParse(RegExp(r'^i:(\d+)$').firstMatch(tag ?? '')?.group(1) ?? '');
  if (ii != null) IncStore.selReq.value = (id, ii);
  if (istAnfrage(tag)) {
    IncPage.anfragenReq.value = id;
  } else if (istVorwarnung(tag)) {
    IncPage.vorwarnReq.value = id;
  } else if (istSchicht(tag)) {
    IncPage.schichtReq.value = id;
  } else if (istReservation(tag)) {
    IncPage.reservationReq.value = id;
  } else if (istMitteilung(tag)) {
    IncPage.mitteilungReq.value = id;
  } else if (istMassnahme(tag)) {
    IncPage.massnahmeReq.value = id;
  } else if (istUmfrage(tag)) {
    IncPage.umfrageReq.value = id;
  } else if (istStellvertretung(tag)) {
    IncPage.stellvertretungReq.value = id;
  } else if (istNachsorge(tag)) {
    IncPage.unterstuetzungReq.value = id;
  } else if (istNachsorgeAnfrage(tag)) {
    IncPage.nachsorgeReq.value = id;
  } else if (istNotfallkontakte(tag)) {
    IncPage.notfallReq.value = id; // eigene Notfallkontakte
  } else if (istGlocke(tag)) {
    IncPage.glockeReq.value = id; // übrige Hinweise und die gesammelte Meldung: Liste der Benachrichtigungen
  } else if (focus) {
    IncPage.focusReq.value = id;
  }
  await prefs.setString('last_acc', id); // zuletzt verwendetes Backend, beim nächsten Start wieder geöffnet (Issue #166)
  // bereits offen: nicht doppelt öffnen
  if (IncPage.openId == id) return;
  nav.popUntil((r) => r.isFirst);
  nav.push(MaterialPageRoute(builder: (_) => IncPage(account: a)));
}

/// Demo-Modus (Issue #74): Einsatz-App mit dem simulierten Backend (demo.dart) öffnen; mode null = bisherigen Stand weiterführen
Future<void> openDemo([String? mode, String? szenario]) async {
  if (navKey.currentState == null) return;
  if (mode != null || !Demo.started) {
    // «Ohne Daten» mit einem angemeldeten Konto: dessen Vorgaben übernehmen (bei mehreren Konten Auswahl, Abbrechen = nicht starten)
    final (ok, src) = mode == 'leer' ? await demoSource() : (true, null);
    if (!ok) return;
    Demo.restart(mode ?? 'bsp', src: src, szenario: szenario);
  }
  final nav = navKey.currentState;
  if (nav == null) return;
  if (mode == null && IncPage.openId == demoId) return;
  nav.popUntil((r) => r.isFirst);
  nav.push(MaterialPageRoute(builder: (_) => IncPage(account: demoAccount())));
}

String? _pendingOpen;

/// Meldung angetippt: payload «Konto-ID|Schlüssel» (ältere Meldungen nur die Konto-ID)
Future<void> _openNote(String? p) async {
  if (p == null || p.isEmpty) return;
  final n = noteAus(p);
  await openAccount(n.acc, focus: true, tag: n.tag);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await I18n.load(); // Mehrsprachigkeit (Issue #66)
  await szenarienLaden(); // Demo-Szenarien (Issue #135)
  onLang = (l) async { // eigene Wahl allen angemeldeten Konten melden (users.lang, Push in dieser Sprache), Dienst lädt sie beim nächsten Abruf
    for (final a in await Accounts.load()) {
      if (a.loggedOut || a.token.isEmpty) continue;
      try {
        await Api(a.base, a.token).call('me/settings', body: {'lang': l}, timeout: const Duration(seconds: 8));
      } catch (_) {}
    }
    if (Platform.isAndroid) service.invoke('poll');
  };
  await initNotes(onTap: (r) {
    alarmStop(); // Meldung angetippt: Weckton aus
    if ((r.actionId ?? '').isNotEmpty) {
      noteAktion(r); // Knopf der Meldung, die App läuft schon
      return;
    }
    _openNote(r.payload);
  });
  final start = await notes.getNotificationAppLaunchDetails();
  if (start?.didNotificationLaunchApp == true) _pendingOpen = start!.notificationResponse?.payload;
  await configureService();
  Beacons.listen(); // iOS: Sichtungen der Fahrzeuge melden, wenn das System die App weckt (Issue #177)
  await Disp.i.load(); // Nachtmodus und Handschuhbedienung (Issue #310)
  CarPlay.i.starten(); // vor der Oberfläche: CarPlay kann die App ohne Fenster starten
  runApp(const SwiftwaterApp());
}

class SwiftwaterApp extends StatefulWidget {
  const SwiftwaterApp({super.key});
  @override
  State<SwiftwaterApp> createState() => _AppState();
}

class _AppState extends State<SwiftwaterApp> with WidgetsBindingObserver {
  Timer? _t;
  int _abfrage = 0; // Generation der Planung: eine abgebrochene plant sich nicht neu
  bool _busy = false;

  void _stopAbfrage() {
    _abfrage++;
    _t?.cancel();
  }

  @override
  void initState() {
    super.initState();
    rangFrage = _rangFrage;
    ausbildungFrage = _ausbildungFrage;
    I18n.changed.addListener(() { if (mounted) setState(() {}); });
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _boot());
  }

  /// CarPlay ist verbunden und am Handy schaut niemand zu: Die Frage erscheint im Auto
  bool get _nurAuto => autoVerbunden.value && autoFrage != null && WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed;

  /// Der Rang genügt nicht: Ausnahme bestätigen lassen; ohne sichtbare Oberfläche nein
  Future<bool> _rangFrage(String rang) async {
    if (_nurAuto) return await autoFrage!(rangFrageText(rang));
    final c = navKey.currentContext;
    return c != null && await confirmDlg(c, rangFrageText(rang), ok: 'Ausnahme bestätigen');
  }

  /// Eine Ausbildung fehlt (und allenfalls der Rang): eine Frage für alles
  Future<bool> _ausbildungFrage(Ausbildungsmangel mangel) async {
    if (_nurAuto) return await autoFrage!(mangel.frage);
    final c = navKey.currentContext;
    return c != null && await confirmDlg(c, mangel.frage, ok: 'Ausnahme bestätigen');
  }

  Future<void> _boot() async {
    unawaited(ensureSounds()); // Töne für kritische Alarme ablegen (Issue #171)
    await requestNotePerms();
    await syncService();
    // nach der Anmeldung für Push erneut prüfen, ob der Vordergrunddienst noch nötig ist (Issue #179)
    unawaited(initPush((id, tag) => openAccount(id, focus: true, tag: tag)).then((_) => syncService()));
    final l = await Accounts.load();
    final p = _pendingOpen;
    _pendingOpen = null;
    final material = await materialAbholen(); // NFC-Tag oder Link bei geschlossener App
    materialHoeren();
    if (p != null && p.isNotEmpty) {
      await _openNote(p);
    } else if (material != null) {
      await openMaterial(material);
    } else {
      // zuletzt verwendetes Backend (Issue #166), sonst bei nur einem Konto dieses; abgemeldete führen zur Kontenliste
      final last = await prefs.getString('last_acc');
      final a = l.where((x) => x.id == last).firstOrNull ?? (l.length == 1 ? l.first : null);
      if (a != null && !a.loggedOut) await openAccount(a.id);
    }
    _iosPoll();
  }

  /// iOS hat keinen Hintergrunddienst, unter Android läuft er nur, wenn er nötig ist (Issue #179): solange die App offen ist, fragt sie
  /// dann selbst ab (Kontenliste, Teilen des Standorts).
  Future<void> _iosPoll() async {
    _stopAbfrage();
    final gen = _abfrage;
    if (Platform.isAndroid && await serviceNeeded()) return;
    Future<void> run() async {
      if (_busy) return;
      _busy = true;
      try {
        await pollAll(track: Platform.isIOS);
        if (Platform.isAndroid && await serviceNeeded()) {
          _stopAbfrage(); // z. B. Einsatz angenommen: ab jetzt fragt der Vordergrunddienst ab
          await syncService();
        }
      } finally {
        _busy = false;
      }
    }

    // adaptiv (monitor.dart naechsteAbfrage): nach jeder Abfrage neu bestimmt
    Future<void> planen() async {
      final s = await naechsteAbfrage();
      if (gen != _abfrage) return;
      _t = Timer(Duration(seconds: s), () async {
        await run();
        if (gen == _abfrage) await planen();
      });
    }

    await planen();
    await run();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) {
      refreshChannels();
      _iosPoll();
      syncService();
      syncPush().then((_) => syncService());
    } else if (s == AppLifecycleState.paused) {
      _stopAbfrage();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopAbfrage();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const blue = Color(0xFF0B3A5B);
    // Nachtmodus und Handschuhbedienung (Issue #310, disp.dart): Nacht = dunkles Schema, alles per ColorFilter rot; Handschuhe = grössere Bedienelemente
    return ListenableBuilder(
        listenable: Disp.i,
        builder: (context, _) {
          final d = Disp.i, vd = d.glove ? const VisualDensity(horizontal: 3, vertical: 3) : null;
          return MaterialApp(
            key: ValueKey('lang${I18n.lang}'), // neue Sprache (Issue #66): ganz neu aufbauen, auch die const-Texte
            navigatorKey: navKey,
            title: 'Swiftwater Rescue',
            debugShowCheckedModeBanner: false,
            themeMode: d.nightNow ? ThemeMode.dark : ThemeMode.system,
            theme: handschuhTheme(ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: blue), useMaterial3: true, visualDensity: vd), d.glove),
            darkTheme: handschuhTheme(ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: blue, brightness: Brightness.dark), useMaterial3: true, visualDensity: vd), d.glove),
            builder: (c, child) {
              var w = child ?? const SizedBox.shrink();
              if (d.glove) w = MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: MediaQuery.of(c).textScaler.clamp(minScaleFactor: 1.15)), child: w);
              w = Sperrschutz(child: w); // gesperrtes Gerät: nur der Alarm, sonst zuerst entsperren
              return d.nightNow ? ColorFiltered(colorFilter: Disp.red, child: w) : w;
            },
            home: HomePage(onIntervalChanged: _iosPoll),
          );
        });
  }
}

/// Handschuhmodus: Knöpfe, Symbolknöpfe und Listenzeilen mindestens 56 px, Tippflächen nie verkleinert.
/// Ausdrückliche Mindestgrössen einzelner Knöpfe bleiben, die Dichte des Themes gilt dank Disp.kompakt auch für sonst kompakte Knöpfe.
ThemeData handschuhTheme(ThemeData t, bool an) {
  if (!an) return t;
  const min = Size(Disp.handschuhMin, Disp.handschuhMin);
  final knopf = ButtonStyle(minimumSize: const WidgetStatePropertyAll(min), tapTargetSize: MaterialTapTargetSize.padded);
  return t.copyWith(
    materialTapTargetSize: MaterialTapTargetSize.padded,
    filledButtonTheme: FilledButtonThemeData(style: knopf),
    elevatedButtonTheme: ElevatedButtonThemeData(style: knopf),
    outlinedButtonTheme: OutlinedButtonThemeData(style: knopf),
    textButtonTheme: TextButtonThemeData(style: knopf),
    iconButtonTheme: IconButtonThemeData(style: knopf),
    listTileTheme: const ListTileThemeData(minTileHeight: Disp.handschuhMin),
  );
}
