// Native Einsatz-App eines Kontos (Gegenstück zu web/index.html, ohne WebView): Karte im Vollbild (flutter_map, drehbar),
// Einsatzkräfte, Externe, Rettlinge, PLS, Suchgebiet, Markierungen und Bereiche, feste Standorte, Nachrichten-Markierungen,
// Helikopter, eigener Standort; Kartenknöpfe rechts unten, Fenster «Ansicht», Seitenfenster und ☰-Menü (menu.dart).
// Alarme crit/high als Vollbild mit Quittieren, Hinweise als Snackbar. Punktwahl und Bereich zeichnen für die Fenster (MapCtl).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/material.dart' as m show Text;
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../disp.dart';
import '../accounts.dart';
import '../api.dart' show appUa;
import '../aufraeumen.dart';
import '../demo.dart';
import '../demo_ui.dart';
import '../home.dart' show LoginPage, snack;
import '../monitor.dart';
import '../push.dart';
import '../service.dart';
import '../sperre.dart';
import '../sys.dart';
import 'abfang.dart';
import 'abfang_calc.dart' show AbfZeile;
import 'abloesung.dart';
import 'area.dart' show bankM;
import 'cc.dart';
import 'anfahrt.dart';
import 'ctx.dart';
import 'spaeter.dart';
import 'dman.dart';
import 'einsatzmenue.dart';
import 'kartenknoepfe.dart';
import 'einsatzort.dart';
import 'einsatzort_regeln.dart';
import 'fach.dart';
import 'gefahrenkataster.dart';
import 'gefahrenkataster_regeln.dart';
import 'geo.dart';
import 'heading.dart';
import 'docs.dart';
import 'flow.dart';
import 'fuehrungsuhr.dart';
import 'hochwasser.dart';
import 'hochwasser_karte.dart';
import 'hydro.dart';
import 'kartenblatt.dart';
import 'kartenrahmen.dart';
import 'meteo.dart';
import 'menu.dart';
import 'msgs.dart';
import 'nachsorge.dart';
import 'notfallkontakte.dart';
import 'people.dart';
import 'photos.dart';
import 'piktogramme.dart';
import 'pois.dart';
import 'prefs.dart';
import 'rd.dart';
import 'material.dart';
import 'material_basis.dart';
import 'mein_material.dart' show matSeite;
import 'massnahmen.dart';
import 'stellvertretung.dart' show StellvertretungSeite;
import 'terminumfragen.dart';
import 'benachrichtigungen.dart';
import 'mitteilungen.dart';
import '../materiallink.dart';
import 'res.dart';
import 'alarmfrage.dart';
import 'dienst.dart';
import 'dienst_wasser.dart';
import 'dienst_regeln.dart';
import 'wasser_regeln.dart';
import 'rueckzug.dart';
import 'reservationen.dart';
import 'schichten.dart';
import 'see_fenster.dart';
import 'sos.dart';
import 'suchangaben.dart';
import 'swept.dart';
import 'tasks.dart';
import 'sperren.dart' show sperrenFrage;
import 'stellen.dart';
import 'store.dart';
import 'uebergabe.dart';
import 'util.dart';
import 'veh.dart';
import 'verfuegbarkeit.dart';
import 'voice.dart';
import 'vorwarnung.dart';
import 'web.dart' show webSpeicherLeeren;
import 'wetter.dart';
import 'wetter_regeln.dart' show wetterUhr;
import 'wind_ebene.dart';
import 'wind_regeln.dart' show windfarbe;
import 'status.dart';
import 'wtime.dart';
import '../i18n.dart';

part 'map_page_alarm.dart';
part 'map_page_bar.dart';
part 'map_page_info.dart';
part 'map_page_layers.dart';
part 'map_page_pw.dart';

const _fitPad = EdgeInsets.fromLTRB(50, 90, 80, 50);
const _homeWaitMs = 20000, _areaWaitMs = 30000;
// Quellen von Kartenereignissen, die von der Person ausgehen (nicht von der App selbst)
const _handSrc = {
  MapEventSource.dragStart,
  MapEventSource.onDrag,
  MapEventSource.multiFingerGestureStart,
  MapEventSource.onMultiFinger,
  MapEventSource.doubleTap,
  MapEventSource.doubleTapHold,
  MapEventSource.doubleTapZoomAnimationController,
  MapEventSource.flingAnimationController,
  MapEventSource.scrollWheel,
  MapEventSource.cursorKeyboardRotation,
  MapEventSource.keyboard,
};

class IncPage extends StatefulWidget {
  const IncPage({super.key, required this.account});
  final Account account;

  /// Konto, dessen Einsatz-App gerade offen ist (openAccount öffnet nicht doppelt)
  static String? openId;

  /// Konto, dessen Einsatz-App nach dem Antippen einer Meldung das Einsatzgebiet zeigen soll (openAccount mit focus)
  static final focusReq = ValueNotifier<String?>(null);

  /// Konto, dessen Einsatz-App die Antwortseite der Verfügbarkeitsanfragen öffnen soll (Meldung angetippt)
  static final anfragenReq = ValueNotifier<String?>(null);

  /// Konto, dessen Einsatz-App die laufenden Vorwarnungen öffnen soll (Meldung angetippt)
  static final vorwarnReq = ValueNotifier<String?>(null);

  /// Konto, dessen Einsatz-App «Meine Schichten» bzw. die eigenen Reservationen öffnen soll (Meldung angetippt)
  static final schichtReq = ValueNotifier<String?>(null), reservationReq = ValueNotifier<String?>(null);

  /// Konto, dessen Einsatz-App «Mitteilungen» öffnen soll (Meldung angetippt)
  static final mitteilungReq = ValueNotifier<String?>(null);

  /// Konto, dessen Einsatz-App «Meine Massnahmen» öffnen soll (Hinweis angetippt)
  static final massnahmeReq = ValueNotifier<String?>(null);

  /// Konto, dessen Einsatz-App «Offene Terminumfragen» öffnen soll (Hinweis angetippt)
  static final umfrageReq = ValueNotifier<String?>(null);

  /// Hinweis zu einer Stellvertretung angetippt (main.dart openAccount): Konto-ID, öffnet «Stellvertretung»
  static final stellvertretungReq = ValueNotifier<String?>(null);

  /// Konto, dessen Einsatz-App «Unterstützung» bzw. die eigenen Einsätze der Nachsorge öffnen soll (Meldung angetippt)
  static final unterstuetzungReq = ValueNotifier<String?>(null), nachsorgeReq = ValueNotifier<String?>(null);

  /// Konto, dessen Einsatz-App die eigenen Notfallkontakte öffnen soll (Meldung angetippt)
  static final notfallReq = ValueNotifier<String?>(null);

  /// Liste der Benachrichtigungen öffnen: Konto-ID nach dem Antippen eines Hinweises ohne eigene Seite oder der gesammelten Meldung
  static final glockeReq = ValueNotifier<String?>(null);

  /// Konto und Material, das die Einsatz-App öffnen soll (NFC-Tag oder Link aus dem Browser)
  static final materialReq = ValueNotifier<(String, MaterialLink)?>(null);

  /// Stand der offenen Einsatz-App: läuft ein Alarm oder nimmt die Person an einem Einsatz teil?
  static IncStore? offen;

  @override
  State<IncPage> createState() => _IncPageState();
}

class _IncPageState extends State<IncPage> implements MapCtl, BlattKarte {
  late final IncStore s = IncStore.leihen(widget.account);
  final mc = MapController();
  late final geo = GeoLayer(s); // Geodaten-Ebene (Issue #182)
  bool _alarmBusy = false; // map_page_alarm.dart
  /// setState für die Extensions in den Teil-Dateien (setState ist dort als @protected nicht erlaubt)
  void _upd(VoidCallback f) => setState(f);
  void _geoSync() {
    if (_mapReady) geo.sync(mc.camera, () => mounted ? setState(() {}) : null);
  }
  final rd = RdState();
  final _sk = GlobalKey<ScaffoldState>();
  StreamSubscription<Toast>? _tSub;
  StreamSubscription<String>? _eSub;
  bool _mapReady = false, _closing = false, _fold = false, _camOpen = false, _noteOpen = false, _fachBusy = false;
  String? _panel;
  int? _follow, _fitted;
  String? _jfollow; // Folgen einer Einsatzkraft einer Partnerorganisation (Schlüssel jk, Issue #60)
  List<String>? _pinfo; // Personeninfo (Issue #105): 'u<user_id>' bzw. 'x<id der Externen>'
  int? _areaFocus; // seit wann das Einsatzgebiet gezeigt werden soll (focusArea)
  String _areaKey = ''; // zuletzt gezeigtes Ziel von focusArea
  double _rot = 0;

  // Punktwahl und Bereich zeichnen
  String? _pickHint;
  Completer<LatLng?>? _pick;
  Completer<List<LatLng>?>? _draw;
  final _drawPts = <LatLng>[];
  Color _drawCol = accOrange;
  bool _drawLine = false; // Linie (Issue #150): mindestens 2 Punkte, nicht geschlossen

  // Startansicht ohne Einsatz (homeView)
  bool _homeDone = false, _homeBusy = false;
  int _homeAt = 0;
  bool _autoBusy = false;
  String _autoKey = '';

  // Helikopter
  J? _air;
  bool _airBusy = false;
  int _airLast = 0;

  late final _glocke = Glocke.von(s);
  late final _wieder = AppLifecycleListener(onResume: _glocke.laden); // im Hintergrund kamen vielleicht Hinweise

  @override
  void initState() {
    super.initState();
    _wieder;
    s.naviFrage = (z) async => mounted ? sperrenFrage(context, s, z) : z;
    IncPage.openId = widget.account.id;
    IncPage.offen = s;
    imEinsatz = () {
      final o = IncPage.offen;
      return o != null && (o.alarm != null || o.joined);
    };
    kanalwechselInApp = (acc, inc) {
      final o = IncPage.offen;
      if (o == null || o.acc.id != acc || inc == null || ji(o.inc?['id']) != inc || o.vx.v?['rn'] is! List) return false;
      unawaited(o.poll()); // der neue Stand bringt den Wechsel
      return true;
    };
    _homeAt = DateTime.now().millisecondsSinceEpoch;
    _tSub = s.toasts.stream.listen((t) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          backgroundColor: t.kind == 'err' ? accRed : (t.kind == 'ok' ? const Color(0xFF1E7A4C) : null),
          content: Text(t.title == null ? t.text : '${t.title}\n${t.text}'),
          duration: Duration(seconds: t.kind == 'err' ? 6 : 4)));
    });
    _eSub = s.events.stream.listen((e) {
      if (e == 'inc') _fitted = null;
      // neuer Notruf (Issue #240): Kamera auf die Person, Folgen und Auto-Übersicht enden
      final sid = e.startsWith('sos:') ? int.tryParse(e.substring(4)) : null, sp = sid == null ? null : sosById(s, sid);
      if (sp != null && sosPos(sp) != null && _mapReady) {
        _stopFollow();
        centerOn(sosPos(sp)!, zoom: math.max(16, mc.camera.zoom));
      }
    });
    s.addListener(_onStore);
    s.vx.addListener(_onVx); // Funk (Issue #113): Sprechtaste, Leiste, Zähler
    Disp.i.addListener(_onDisp); // Nachtmodus, Handschuhmodus (Issue #310)
    IncPage.focusReq.addListener(_onFocusReq);
    _onFocusReq();
    IncPage.anfragenReq.addListener(_onAnfragenReq);
    IncPage.vorwarnReq.addListener(_onVorwarnReq);
    IncPage.schichtReq.addListener(_onSchichtReq);
    IncPage.reservationReq.addListener(_onReservationReq);
    IncPage.mitteilungReq.addListener(_onMitteilungReq);
    IncPage.massnahmeReq.addListener(_onMassnahmeReq);
    IncPage.umfrageReq.addListener(_onUmfrageReq);
    IncPage.stellvertretungReq.addListener(_onStellvertretungReq);
    IncPage.unterstuetzungReq.addListener(_onUnterstuetzungReq);
    IncPage.nachsorgeReq.addListener(_onNachsorgeReq);
    IncPage.notfallReq.addListener(_onNotfallReq);
    IncPage.glockeReq.addListener(_onGlockeReq);
    IncPage.materialReq.addListener(_onMaterialReq);
    s.start();
    _glocke.start();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _onAnfragenReq();
      _onVorwarnReq();
      _onSchichtReq();
      _onReservationReq();
      _onMitteilungReq();
      _onMassnahmeReq();
      _onUmfrageReq();
      _onStellvertretungReq();
      _onUnterstuetzungReq();
      _onNachsorgeReq();
      _onNotfallReq();
      _onGlockeReq();
      _onMaterialReq();
      _askLocation();
      // Demo-Modus (Issue #74): Erklärung beim ersten Öffnen
      if (s.demo && !Demo.i.welcomed && mounted) {
        Demo.i.welcomed = true;
        demoPanel(context, _demoChanged, first: true);
      }
    });
  }

  void _onDisp() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    if (IncPage.openId == widget.account.id) IncPage.openId = null;
    if (identical(IncPage.offen, s)) IncPage.offen = null;
    IncPage.materialReq.removeListener(_onMaterialReq);
    IncPage.focusReq.removeListener(_onFocusReq);
    IncPage.anfragenReq.removeListener(_onAnfragenReq);
    IncPage.vorwarnReq.removeListener(_onVorwarnReq);
    IncPage.schichtReq.removeListener(_onSchichtReq);
    IncPage.reservationReq.removeListener(_onReservationReq);
    IncPage.mitteilungReq.removeListener(_onMitteilungReq);
    IncPage.massnahmeReq.removeListener(_onMassnahmeReq);
    IncPage.umfrageReq.removeListener(_onUmfrageReq);
    IncPage.stellvertretungReq.removeListener(_onStellvertretungReq);
    IncPage.unterstuetzungReq.removeListener(_onUnterstuetzungReq);
    IncPage.nachsorgeReq.removeListener(_onNachsorgeReq);
    IncPage.notfallReq.removeListener(_onNotfallReq);
    IncPage.glockeReq.removeListener(_onGlockeReq);
    _wieder.dispose();
    _glocke.stop();
    s.removeListener(_onStore);
    s.vx.removeListener(_onVx);
    Disp.i.removeListener(_onDisp);
    Disp.i.sync(inc: false); // Bildschirm darf wieder ausgehen
    _tSub?.cancel();
    _eSub?.cancel();
    headingWatch(false);
    s.freigeben();
    rd.dispose();
    super.dispose();
  }

  /// Standort gleich beim Öffnen erlauben lassen; danach einmalig um «Immer zulassen» bitten (Teilen bei gesperrtem Bildschirm, track.dart).
  Future<void> _askLocation() async {
    if (await requestLocation() != locInUse || !mounted || s.demo) return; // Demo: kein Teilen im Hintergrund
    if (await prefs.getBool('bgAsked') == true || !mounted) return;
    await prefs.setBool('bgAsked', true);
    if (!mounted) return;
    final go = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
              title: const Text('Standort «Immer zulassen»?'),
              content: Text('Damit die Einsatzleitung deinen Standort im Einsatz auch bei gesperrtem Bildschirm oder geschlossener App sieht, '
                  'braucht die App den Standort «Immer». Geteilt wird nur, solange du an einem Einsatz teilnimmst und deine Einrückoption den Standort teilt.\n\n'
                  '${Platform.isAndroid ? 'Wähle auf der nächsten Seite «Immer zulassen».' : 'Wähle «Immer erlauben» bzw. in den Einstellungen «Immer».'} Ändern kannst du es jederzeit in den Einstellungen der App.'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Später')),
                FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Weiter')),
              ],
            ));
    if (go == true) {
      await requestBackgroundLocation();
      await syncService();
    }
  }

  /// Demo-Modus: Leitungsrechte umgeschaltet, Rechte und Stand neu laden
  void _demoChanged() {
    s.reloadMe().then((_) => s.poll());
  }

  // ---------- Abmelden ----------
  Future<void> _logout({required bool byServer}) async {
    if (_closing) return;
    _closing = true;
    final a = widget.account;
    if (s.demo) { // Demo-Modus: «Abmelden» beendet das Demo, kein Konto
      Navigator.of(context).popUntil((r) => r.isFirst);
      return;
    }
    await pushForget(a);
    if (!byServer) await a.api.logout();
    // Tokens und Daten des Kontos verlassen das Gerät; wartende Fotos bleiben nur, wenn der Server abgemeldet hat
    await kontoAbmelden(a.id, fotos: !byServer);
    await webSpeicherLeeren();
    await syncService();
    if (!mounted) return;
    final nav = Navigator.of(context);
    nav.popUntil((r) => r.isFirst);
    if (byServer) {
      nav.push(MaterialPageRoute(builder: (_) => LoginPage(relogin: a)));
      snack(nav.context, 'Bei ${a.label} abgemeldet. Bitte neu anmelden.');
    }
  }

  // ---------- Reaktion auf neuen Stand ----------
  void _onVx() {
    if (mounted) setState(() {});
  }

  void _onStore() {
    if (!mounted) return;
    if (s.unauth) {
      _logout(byServer: true);
      return;
    }
    if (_follow != null) {
      final p = _partOf(_follow!);
      if (p == null) {
        _follow = null;
      } else if (_mapReady) {
        mc.move(llOf(p)!, mc.camera.zoom);
      }
    }
    if (_jfollow != null) {
      final p = jointPerson(s, _jfollow!);
      if (p == null || llOf(p) == null) {
        _jfollow = null;
      } else if (_mapReady) {
        mc.move(llOf(p)!, mc.camera.zoom);
      }
    }
    if (_mapReady) {
      final i = s.inc;
      if (_areaFocus != null) _focusNow();
      if (i != null && _fitted != ji(i['id'])) _startView(i);
      if (i == null) _homeView();
      if (s.autoView) _autoFit();
      _airPoll();
      _geoSync();
    }
    // Rückzugsalarm: Menü, Dialoge und andere Seiten dürfen das Vollbild nicht verdecken
    if (s.rzVollbild) {
      closeMenu();
      final r = ModalRoute.of(context);
      if (r != null && !r.isCurrent) Navigator.of(context).popUntil((x) => identical(x, r));
    }
    setState(() {});
  }

  J? _partOf(int uid) =>
      s.participants.where((p) => ji(p['user_id']) == uid && p['lat'] != null && p['left_at'] == null && p['mode'] != 'declined').firstOrNull;

  List<J> get _actParts => s.participants.where((p) => p['lat'] != null && p['left_at'] == null && p['mode'] != 'declined').toList();
  List<J> get _exts => s.externals.where((x) => x['lat'] != null && x['removed'] != 1 && x['removed'] != true).toList();

  // Startansicht beim Öffnen des Einsatzes: alle aktiven Positionen (startView)
  void _startView(J i) {
    if (s.autoView) {
      _fitted = ji(i['id']);
      return;
    }
    final pts = <LatLng>[
      ..._actParts.map((p) => llOf(p)!),
      ..._exts.map((p) => llOf(p)!),
      ...s.rescuees.where((r) => r['lat'] != null && r['rescued_at'] == null).map((r) => llOf(r)!),
      ...s.plsList().where((p) => p.on).map((p) => LatLng(p.lat, p.lon)),
      ?llOf(s.ort),
    ];
    if (pts.isEmpty) {
      final p = s.plsList().firstOrNull;
      if (p == null) return;
      pts.add(LatLng(p.lat, p.lon));
    }
    _fitted = ji(i['id']);
    _homeDone = true;
    _fitRaw(pts);
  }

  // Startansicht ohne Einsatz: eigener Standort und eingeblendete feste Standorte (homeView)
  void _homeView() {
    if (_homeDone) return;
    final me = s.selfAt;
    final pl = s.vis('place') ? s.places.where((p) => placeShown(s, p)).expand((p) => placePts(p)).toList() : <LatLng>[];
    final pts = [?me, ...pl];
    if (pts.isEmpty) return;
    _homeBusy = true;
    _fitRaw(pts);
    _homeBusy = false;
    if (me != null || DateTime.now().millisecondsSinceEpoch - _homeAt > _homeWaitMs) _homeDone = true;
  }

  List<LatLng> _overviewPts() => [
        if (s.vis('app')) ..._actParts.map((p) => llOf(p)!),
        if (s.vis('ext')) ..._exts.map((p) => llOf(p)!),
        if (s.vis('res')) ...s.rescuees.where((r) => r['lat'] != null && r['rescued_at'] == null).map((r) => llOf(r)!),
        if (s.vis('pls')) ...s.plsList().where((p) => p.on).map((p) => LatLng(p.lat, p.lon)),
        if (s.vis('ort')) ?llOf(s.ort),
      ];

  void _autoFit() {
    final pts = _overviewPts();
    final k = pts.map((p) => '${p.latitude.toStringAsFixed(5)},${p.longitude.toStringAsFixed(5)}').join(';');
    if (k == _autoKey || pts.isEmpty) return;
    _autoKey = k;
    _autoBusy = true;
    _fitRaw(pts);
    _autoBusy = false;
  }

  /// Karte hat eine echte Grösse. Nach dem Antippen einer Meldung (App kalt gestartet bzw. aus dem Hintergrund geholt) meldet
  /// flutter_map onMapReady, bevor das System die Grösse des Bildschirms liefert (0 × 0 bzw. kImpossibleSize). Ein fitCamera gegen
  /// diese Grösse ergibt Zoom 0 bzw. NaN, die Karte blieb grau ohne Kacheln.
  bool get _camOk {
    final z = mc.camera.nonRotatedSize;
    return z.width > 0 && z.height > 0 && z.width.isFinite && z.height.isFinite;
  }

  List<LatLng>? _fitLater; // Ausschnitt, der auf die Grösse der Karte wartet

  void _fitRaw(List<LatLng> pts) {
    if (!_mapReady || pts.isEmpty) return;
    if (!_camOk) {
      _fitLater = pts; // nachgeholt bei MapEventNonRotatedSizeChange
      return;
    }
    _fitLater = null;
    if (pts.length == 1 || pts.every((p) => geoDist(p, pts.first) < 20)) {
      mc.move(pts.first, 15);
    } else {
      mc.fitCamera(CameraFit.coordinates(coordinates: pts, padding: _fitPad, maxZoom: 17));
    }
    final c = mc.camera; // Rückfall, falls die Anpassung trotzdem keinen gültigen Ausschnitt ergab
    if (!c.zoom.isFinite || !c.center.latitude.isFinite || !c.center.longitude.isFinite) mc.move(pts.first, 13);
  }

  void _stopFollow() {
    if (_follow != null || _jfollow != null || s.autoView) {
      _follow = null;
      _jfollow = null;
      if (s.autoView) s.setAuto(false);
      setState(() {});
    }
  }

  // ---------- MapCtl ----------
  @override
  void centerOn(LatLng p, {double? zoom}) {
    _stopFollow();
    mc.move(p, zoom ?? math.max(mc.camera.zoom, 15));
  }

  /// Element im oberen Teil der Karte zeigen, wenn das Blatt es sonst verdeckt (SWRescue/SwiftwaterRescue#344)
  @override
  void freistellen(LatLng p) {
    if (!_mapReady) return;
    final h = mc.camera.nonRotatedSize.height, y = mc.camera.latLngToScreenOffset(p).dy;
    if (y >= 0 && y < h * .35) return;
    _stopFollow();
    mc.move(p, mc.camera.zoom, offset: Offset(0, -h * .28));
  }

  @override
  void fitPts(List<LatLng> pts) {
    _stopFollow();
    _fitRaw(pts);
  }

  @override
  void follow(int? userId) {
    if (s.autoView) s.setAuto(false);
    setState(() {
      _follow = userId;
      _jfollow = null;
    });
    if (userId != null) {
      final p = _partOf(userId);
      if (p != null) mc.move(llOf(p)!, mc.camera.zoom);
    }
  }

  @override
  int? get followId => _follow;

  @override
  void followJ(String? key) {
    if (s.autoView) s.setAuto(false);
    setState(() {
      _jfollow = key;
      _follow = null;
    });
    final p = key == null ? null : jointPerson(s, key);
    if (p != null && llOf(p) != null) mc.move(llOf(p)!, mc.camera.zoom);
  }

  @override
  String? get followJId => _jfollow;

  @override
  Future<LatLng?> pickPoint(String hint) {
    _pick?.complete(null);
    final c = Completer<LatLng?>();
    _closeOverlays();
    setState(() {
      _pick = c;
      _pickHint = hint;
    });
    return c.future;
  }

  @override
  Future<List<LatLng>?> drawArea(String hint, {Color color = accOrange, bool line = false}) {
    _draw?.complete(null);
    final c = Completer<List<LatLng>?>();
    _closeOverlays();
    setState(() {
      _draw = c;
      _drawPts.clear();
      _drawCol = color;
      _drawLine = line;
      _pickHint = hint;
    });
    return c.future;
  }

  void _closeOverlays() {
    if (_sk.currentState?.isDrawerOpen == true) Navigator.of(context).pop();
    _panel = null;
    _camOpen = false;
  }

  /// Seitenfenster zeigen (null = schliessen). Kein Umschalten: nach dem Speichern rufen die Fenster openPanel mit dem
  /// eigenen Fenster auf, das dabei offen bleiben muss (Issue #151: sonst schloss es sich, und der Dialog für den PLS kam nicht).
  @override
  void openPanel(String? p) {
    if (p != null && _sk.currentState?.isDrawerOpen == true) Navigator.of(context).pop();
    setState(() => _panel = p);
  }

  /// Kartenknöpfe: offenes Fenster schliessen, sonst öffnen
  void _togglePanel(String p) => openPanel(_panel == p ? null : p);

  @override
  BuildContext get ctx => context;

  @override
  void closeMenu() {
    if (_sk.currentState?.isDrawerOpen == true) Navigator.of(context).pop();
  }

  /// Eckpunkte des Suchgebiets (key = Teilgebiet), leer ohne berechnetes Gebiet
  List<LatLng> _areaPts([String? key]) {
    final a = s.area;
    final pts = <LatLng>[];
    if (a == null) return pts;
    void add(List<List<LatLng>> polys, List<({LatLng c, double r})> circles) {
      for (final pl in polys) {
        pts.addAll(pl);
      }
      for (final c in circles) {
        final d = c.r / 111320;
        pts.addAll([
          LatLng(c.c.latitude + d, c.c.longitude),
          LatLng(c.c.latitude - d, c.c.longitude),
          LatLng(c.c.latitude, c.c.longitude + d / math.cos(deg2rad(c.c.latitude))),
          LatLng(c.c.latitude, c.c.longitude - d / math.cos(deg2rad(c.c.latitude))),
        ]);
      }
    }

    if (key == null) {
      add(a.polys, a.circles);
    } else {
      final p = a.parts.where((x) => x.key == key).firstOrNull;
      if (p != null) add(p.polys, p.circles);
    }
    return pts;
  }

  @override
  void fitArea([String? key]) {
    final pts = _areaPts(key);
    if (pts.isEmpty) {
      s.toast('Kein Suchgebiet', 'info');
      return;
    }
    fitPts(pts);
    if (MediaQuery.of(context).size.width < 760) setState(() => _panel = null);
  }

  // Einsatzgebiet zeigen (Feedback zu #108, wie focusArea in index.html): nach dem Antippen einer Meldung und nach dem Annehmen.
  // Suchgebiet mit den PLS, ohne Einsatzkräfte; solange das Suchgebiet noch berechnet wird, die PLS. Wartet höchstens _areaWaitMs,
  // ersetzt die Startansicht und endet beim Verschieben der Karte von Hand.
  void _onFocusReq() {
    if (IncPage.focusReq.value != widget.account.id) return;
    IncPage.focusReq.value = null;
    focusArea();
  }

  void _onAnfragenReq() {
    if (!mounted || IncPage.anfragenReq.value != widget.account.id) return;
    IncPage.anfragenReq.value = null;
    if (identical(AnfragenSeite.offen, s)) {
      anfragenStand.value++;
      return;
    }
    closeMenu();
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => AnfragenSeite(s: s)));
  }

  void _onVorwarnReq() {
    if (!mounted || IncPage.vorwarnReq.value != widget.account.id) return;
    IncPage.vorwarnReq.value = null;
    if (identical(VorwarnungSeite.offen, s)) {
      vorwarnStand.value++;
      return;
    }
    closeMenu();
    _vorwarnungen();
  }

  void _onSchichtReq() => _seiteAusMeldung(IncPage.schichtReq, MeineSchichtenSeite.offen, schichtStand, () => MeineSchichtenSeite(s: s));
  void _onReservationReq() => _seiteAusMeldung(IncPage.reservationReq, ReservationenSeite.offen, reservationStand, () => ReservationenSeite(s: s));
  void _onMassnahmeReq() => _seiteAusMeldung(IncPage.massnahmeReq, MassnahmenSeite.offen, massnahmeStand, () => MassnahmenSeite(s: s));
  void _onUmfrageReq() => _seiteAusMeldung(IncPage.umfrageReq, TerminumfragenSeite.offen, umfrageStand, () => TerminumfragenSeite(s: s));

  void _onStellvertretungReq() => _seiteAusMeldung(IncPage.stellvertretungReq, StellvertretungSeite.offen, stellvertretungStand, () => StellvertretungSeite(s: s));
  void _onMitteilungReq() => _seiteAusMeldung(IncPage.mitteilungReq, MitteilungenSeite.offen, mitteilungStand, () => MitteilungenSeite(s: s));
  void _onUnterstuetzungReq() => _seiteAusMeldung(IncPage.unterstuetzungReq, UnterstuetzungSeite.offen, nachsorgeStand, () => UnterstuetzungSeite(s: s, openPrefs: _openPrefs));
  void _onNachsorgeReq() => _seiteAusMeldung(IncPage.nachsorgeReq, NachsorgeSeite.offen, nachsorgeStand, () => NachsorgeSeite(s: s, openPrefs: _openPrefs));
  void _onNotfallReq() => _seiteAusMeldung(IncPage.notfallReq, NotfallkontakteSeite.offen, notfallStand, () => NotfallkontakteSeite(s: s));

  /// Liste der Benachrichtigungen; ein älterer Server hat keine, dann bleibt es bei der Karte
  Future<void> _onGlockeReq() async {
    if (!mounted || IncPage.glockeReq.value != widget.account.id) return;
    IncPage.glockeReq.value = null;
    await _glocke.laden();
    if (!mounted || !_glocke.da || s.alarm != null || s.rzVollbild) return;
    if (identical(BenachrichtigungenSeite.offen, s)) {
      benachrichtigungStand.value++;
      return;
    }
    closeMenu();
    benachrichtigungenOeffnen(context, s);
  }

  /// Material aus Tag oder Link: Erst wenn der Stand da ist, steht fest, ob die Person im Einsatz ist. Dann fragt die App zuerst.
  Future<void> _onMaterialReq() async {
    final r = IncPage.materialReq.value;
    if (!mounted || r == null || r.$1 != widget.account.id) return;
    IncPage.materialReq.value = null;
    for (var i = 0; i < 50 && mounted && s.st == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (!mounted || s.alarm != null || s.rzVollbild) return;
    if (s.inc != null && s.joined) {
      if (!await confirmDlg(context, 'Du bist im Einsatz. Der Einsatz läuft weiter, während du das Material ansiehst.', title: 'Material öffnen?', ok: 'Material öffnen', cancel: 'Im Einsatz bleiben')) return;
      if (!mounted || s.alarm != null || s.rzVollbild) return;
    }
    closeMenu();
    if (!s.modul('material')) return matHinweis(context, 'Deine Organisation nutzt die Materialverwaltung nicht.', fehler: true);
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => MatAlarmschutz(s: s, child: matSeite(MatZugang.von(s), r.$2.adresse))));
  }

  /// Seite nach dem Antippen einer Meldung öffnen bzw. die offene neu laden; steht ein Alarm auf der Karte, hat er Vorrang
  void _seiteAusMeldung(ValueNotifier<String?> req, IncStore? offen, ValueNotifier<int> stand, Widget Function() seite) {
    if (!mounted || req.value != widget.account.id) return;
    req.value = null;
    if (s.alarm != null || s.rzVollbild) return;
    if (identical(offen, s)) {
      stand.value++;
      return;
    }
    closeMenu();
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => seite()));
  }

  void _vorwarnungen() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => VorwarnungSeite(s: s)));

  @override
  void focusArea() {
    _areaFocus = DateTime.now().millisecondsSinceEpoch;
    if (mounted && MediaQuery.of(context).size.width < 760) {
      _sk.currentState?.closeDrawer();
      setState(() => _panel = null);
    }
    _focusNow();
  }

  void _focusNow() {
    final i = s.inc;
    if (_areaFocus == null || !_mapReady || i == null) return;
    if (DateTime.now().millisecondsSinceEpoch - _areaFocus! > _areaWaitMs) {
      _areaFocus = null;
      return;
    }
    final area = s.feat('area') ? _areaPts() : <LatLng>[];
    final pls = s.plsList(), on = pls.where((p) => p.on).toList();
    final pts = [...area, ...(on.isNotEmpty ? on : pls).map((p) => LatLng(p.lat, p.lon))];
    if (pts.isEmpty) pts.addAll([?llOf(s.ort)]);
    if (pts.isEmpty) return; // noch kein PLS: beim nächsten Polling
    // Nur bei geändertem Ziel neu ausrichten (Issue #225), sonst springt die Karte bei jeder Aktualisierung auf dieselben PLS zurück
    final k = '$_areaFocus|${pts.map((p) => '${p.latitude.toStringAsFixed(5)},${p.longitude.toStringAsFixed(5)}').join(';')}';
    if (area.isEmpty && k == _areaKey) return;
    _areaKey = k;
    if (area.isNotEmpty || !s.feat('area')) _areaFocus = null;
    _fitted = ji(i['id']);
    _homeDone = true;
    _follow = null;
    _jfollow = null;
    if (s.autoView) s.setAuto(false);
    _fitRaw(pts);
  }

  @override
  void openRd() => openPanel('rd');

  @override
  void personInfo(String key) {
    final p = _pinfoItems([key]).firstOrNull;
    if (p == null) return;
    _stopFollow();
    centerOn(llOf(p.$1)!);
    setState(() => _pinfo = [key]);
  }

  // ---------- Helikopter ----------
  bool get _airOn => s.inc != null && jb(s.st?['air']);

  void _airPoll() {
    if (!_airOn || !s.vis('air')) {
      _air = null;
      return;
    }
    final n = DateTime.now().millisecondsSinceEpoch;
    if (_airBusy || n - _airLast < 3500) return;
    _airBusy = true;
    _airLast = n;
    s.api.call('incident/air').then((d) => _air = d).catchError((e) => _air = {'air': [], 'err': '$e'}).whenComplete(() {
      _airBusy = false;
      if (mounted) setState(() {});
    });
  }

  // ---------- Kartentipp ----------
  void _onTap(LatLng p) {
    if (_draw != null) {
      setState(() => _drawPts.add(p));
      return;
    }
    if (_pick != null) {
      final c = _pick!;
      setState(() {
        _pick = null;
        _pickHint = null;
      });
      c.complete(p);
      return;
    }
    if (_camOpen) setState(() => _camOpen = false);
    if (_pinfo != null) setState(() => _pinfo = null); // Antippen der leeren Karte schliesst die Personeninfo
    if (seeTippen(s, p)) {
      if (_panel != 'see' && s.feldwahl.length == 1) openPanel('see'); // dort meldet die Leitung die Auswahl
      return;
    }
    if (!_sweptTap(p)) _fachTap(p); // abgesuchte Strecken (Issue #243), sonst Angaben der Fachkarten (Issue #184)
  }

  void _cancelPick() {
    final c = _pick, d = _draw;
    setState(() {
      _pick = null;
      _draw = null;
      _pickHint = null;
    });
    c?.complete(null);
    d?.complete(null);
  }

  void _finishDraw() {
    if (_drawPts.length < (_drawLine ? 2 : 3)) {
      s.toast(_drawLine ? 'Mindestens zwei Punkte antippen' : 'Mindestens drei Eckpunkte antippen', 'info');
      return;
    }
    final d = _draw!;
    final pts = List<LatLng>.from(_drawPts);
    setState(() {
      _draw = null;
      _pickHint = null;
      _drawPts.clear();
    });
    d.complete(pts);
  }


  void _openPrefs() {
    closeMenu();
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => PrefsPage(s: s, onLogout: () => _logout(byServer: false))));
  }

  @override
  Widget build(BuildContext context) {
    if (s.mustChange) return _MustChange(s: s, onLogout: () => _logout(byServer: false));
    final w = MediaQuery.of(context).size.width, narrow = w < 760;
    final pw = _panelWidget(), note = _note(), stufen = _stufenLegende();
    final prov = s.prov;
    // Nachtmodus «nach Sonnenuntergang» am PLS, sonst am eigenen Standort; Bildschirm wach halten, solange ein Einsatz angezeigt wird (Issue #310)
    final il = s.inc?['lat'], io = s.inc?['lon'], dp = s.devPos;
    Disp.i.sync(inc: s.inc != null, lat: il is num ? il.toDouble() : dp?.latitude, lon: io is num ? io.toDouble() : dp?.longitude);
    return PopScope(
        canPop: _panel == null && !_picking && !s.anfZeigen && !s.rzVollbild,
        onPopInvokedWithResult: (did, _) {
          if (did || s.rzVollbild) return;
          if (_picking) {
            _cancelPick();
          } else if (s.anfZeigen) {
            s.anfZurKarte(true); // die Ansicht bleibt in Gebrauch, zurück über den Kartenknopf
          } else {
            setState(() => _panel = null);
          }
        },
        child: Scaffold(
            key: _sk,
            drawerEnableOpenDragGesture: !s.rzVollbild,
            drawer: Drawer(
                width: math.min(w * .92, 440),
                child: !s.ready
                    ? const Center(child: CircularProgressIndicator())
                    : IncMenu(s: s, map: this, openPrefs: _openPrefs, plsPick: (c, {res}) => plsPick(c, s, this, res: res))),
            body: Stack(children: [
              FlutterMap(
                  mapController: mc,
                  options: MapOptions(
                      initialCenter: const LatLng(46.8, 8.2),
                      initialZoom: 8,
                      maxZoom: 19,
                      interactionOptions: const InteractionOptions(flags: InteractiveFlag.all),
                      onTap: (_, p) => _onTap(p),
                      onLongPress: (_, p) => _langerDruck(p),
                      onMapReady: () {
                        _mapReady = true;
                        _onStore();
                      },
                      onMapEvent: (e) {
                        if (e is MapEventNonRotatedSizeChange && _fitLater != null && _camOk) {
                          final p = _fitLater!;
                          _fitLater = null;
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted) _fitRaw(p);
                          });
                        }
                        if (e is MapEventRotate || e is MapEventRotateEnd) setState(() => _rot = mc.camera.rotation);
                        if (e is MapEventMoveEnd || e is MapEventFlingAnimationEnd || e is MapEventDoubleTapZoomEnd || e is MapEventScrollWheelZoom) _geoSync();
                        // Von Hand verschoben, gezoomt oder gedreht (Issue #225): flutter_map meldet den Beginn mit dragStart bzw.
                        // multiFingerGestureStart, nicht mit onDrag/onMultiFinger; die frühere Prüfung griff deshalb nie, und
                        // Einsatzgebiet, Startansicht und Folgen setzten die Karte bei jedem Polling zurück.
                        if (_handSrc.contains(e.source) && e is! MapEventMoveEnd && e is! MapEventFlingAnimationEnd && e is! MapEventDoubleTapZoomEnd) {
                          if (!_homeBusy) _homeDone = true;
                          _areaFocus = null;
                          _fitLater = null;
                          if (!_autoBusy) _stopFollow();
                        }
                      }),
                  children: [
                    // Grundkarte (Issue #106), nur in ihrer Abdeckung
                    TileLayer(
                        key: ValueKey('base_${prov.k}'),
                        urlTemplate: prov.url,
                        subdomains: prov.sub.isEmpty ? const ['a', 'b', 'c'] : prov.sub,
                        tileBounds: prov.bounds,
                        userAgentPackageName: 'ch.swiftwaterrescue.app',
                        maxNativeZoom: prov.nat,
                        maxZoom: 19,
                        tileBuilder: Disp.i.nightNow ? (c, w, t) => ColorFiltered(colorFilter: Disp.dim, child: w) : null), // Nachtmodus (Issue #310): Karte abgedunkelt
                    // Fachkarten von geo.admin.ch (Issue #184) über der Grundkarte, unter allen Einsatzebenen
                    for (final f in s.fachSichtbar)
                      TileLayer(
                          key: ValueKey('fach_${f.k}'),
                          urlTemplate: f.url,
                          userAgentPackageName: 'ch.swiftwaterrescue.app',
                          tileBounds: f.raum,
                          maxNativeZoom: f.nat,
                          maxZoom: 19,
                          tileDisplay: TileDisplay.instantaneous(opacity: (s.fachDeck / 100 * f.deck).clamp(0.05, 1).toDouble())),
                    Wetterebenen(s.wetter, tippen: _picking ? null : _windBlatt), // Regen, Blitze und Wind über den Fachkarten, unter allen Einsatzebenen
                    ..._layers(context),
                    // Quellenangabe der Grundkarte (und Luftbild); seit flutter_map 8.4 als ExpandableAttributionLayer
                    ExpandableAttributionLayer(
                        customButtonTooltipTextBuilder: (offen) => offen ? 'Quellen ausblenden' : 'Quellen anzeigen',
                        expandedBuilder: (_) => ListenableBuilder(listenable: s.wetter, builder: (_, _) => Text([prov.attrText, ...{for (final f in s.fachSichtbar) f.attr}, ...wetterQuellen(s.wetter), if (_airOn && _air?['src'] is Map) js(jm(_air!['src'])['name'])].join(' | ')))),
                  ]),
              // neben dem offenen Fenster statt darunter
              Positioned(left: 0, top: 0, right: (pw != null && !narrow) ? 400 : 0, child: _topBar()),
              if (!s.ready && s.fatal == null) const Center(child: CircularProgressIndicator()),
              if (s.fatal != null && s.st == null)
                Center(
                    child: Card(
                        child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(mainAxisSize: MainAxisSize.min, children: [
                              Text('Verbindung zu ${widget.account.label} fehlgeschlagen'),
                              Mut(s.fatal!),
                              const SizedBox(height: 8),
                              FilledButton(onPressed: s.boot, child: const Text('Erneut versuchen')),
                            ])))),
              if (!(narrow && pw != null))
                Positioned(
                    right: (pw != null && !narrow) ? 408 : 6,
                    bottom: 24,
                    child: SafeArea(
                        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      if (_camOpen) Padding(padding: const EdgeInsets.only(right: 8), child: _camMenu()),
                      _buttons(),
                    ]))),
              // Hinweis zum Suchgebiet unten links, nicht über dem offenen Menü «Kamerafokus»; die Sprechtaste (Funk, Issue #113) steht links darüber, der Hinweis bleibt an seinem Platz
              if (!_camOpen && !(narrow && pw != null && note == null && stufen == null))
                Positioned(
                    left: 10,
                    right: ((pw != null && !narrow) ? 402 : 0) + ((narrow && pw != null) ? 10 : _knopfBreite + 8),
                    bottom: 24,
                    child: SafeArea(
                        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      if (pw == null && voiceFab(context, s.vx) != null) ...[voiceFab(context, s.vx)!, const SizedBox(height: 8)],
                      if (stufen != null) ...[stufen, if (note != null) const SizedBox(height: 6)],
                      if (note != null) Align(alignment: Alignment.bottomLeft, child: note),
                      // Zeit der Wetterdaten, Leiste «Verlauf und Prognose» oder «Wetter am Einsatzort»
                      if (!_picking && !(narrow && pw != null)) Padding(padding: const EdgeInsets.only(top: 6), child: Wetterfuss(s.wetter)),
                    ]))),
              // Personeninfo über den Kartenknöpfen, ganz im Bild und neben dem Notruf (SWRescue/SwiftwaterRescue#278)
              if (!(narrow && pw != null)) ?_pinfoFenster((pw != null && !narrow) ? 400 : 0),
              if (pw != null)
                Positioned(
                    right: 0,
                    top: 0,
                    bottom: 0,
                    width: narrow ? w : 400,
                    child: Material(elevation: 8, child: SafeArea(left: false, child: pw))),
              if (voiceBar(context, s.vx) != null && !(narrow && pw != null))
                Positioned(left: 10, right: (pw != null && !narrow) ? 412 : 10, top: 0, child: SafeArea(child: Padding(padding: const EdgeInsets.only(top: 64), child: Align(alignment: Alignment.topCenter, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: voiceBar(context, s.vx)))))),
              // Ansicht «Anfahrt» über der Karte, nur der Alarm liegt darüber
              if (s.anfZeigen && !_picking) Positioned.fill(child: AnfahrtAnsicht(key: ValueKey('anf${s.inc?['id']}'), s: s, map: this)),
              // Rückfrage bei einem weiteren Alarm unten im Bild, der Notruf oben links bleibt frei
              if (s.alarmfragen.isNotEmpty)
                Positioned(left: 8, right: 8, top: 150, bottom: 8, child: SafeArea(child: AlarmfrageKarten(key: const Key('alarmfragen'), s: s))),
              if (s.alarm != null) ...[const AlarmMarke(), _alarm(s.alarm!)],
              // Rückzugsalarm zuoberst, bis die Person geantwortet hat
              if (s.rzVollbild) ...[const AlarmMarke(), Positioned.fill(child: RueckzugVollbild(key: ValueKey('rz${s.rz?['id']}'), s: s))],
            ])));
  }
}
