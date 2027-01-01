// Regen, Blitze und Wind auf der Karte (Gegenstück zu Wetterstand in wetterebenen.ts der Web-App): Wahl dieses Geräts, aktuelle Lage,
// «Verlauf und Prognose» und «Wetter am Einsatzort». Die Karte zeigt nie ein anderes Bild als angeschrieben: Lädt es noch, bleibt sie leer.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api.dart';
import 'util.dart';
import 'wetter_regeln.dart';
import 'wind_regeln.dart';

/// Ohne Bedienung schliesst «Verlauf und Prognose», damit niemand ein anderes Bild für das aktuelle hält.
const _ruhe = Duration(minutes: 1);

/// So lange steht ein Bild beim Abspielen.
const _bilddauer = Duration(milliseconds: 450);
const _nachfragen = Duration(minutes: 1);

/// Lädt der Server noch, kommt die nächste Frage früher.
const _nachfragenLaedt = Duration(seconds: 5);
const _nachladen = Duration(seconds: 3);
const _prognoseVeraltet = Duration(minutes: 180);

/// Nur so viele Bilder voraus sind entpackt: Ein Regenbild belegt entpackt ein Vielfaches der Datei.
const _voraus = 3;

/// Je Ebene Zeit und Zustand der aktuellen Lage
typedef Ebenenstand = ({String art, String? zeit, int? minuten, Frische frische, bool laedt});

enum Bildzustand { laedt, fehlt, da }

/// Was die Karte vom Wind zeigt: Stationen mit ihrer Messzeit oder das Feld der Prognose. Die Fläche der Böen fehlt neben dem Regen,
/// sonst wären beide nicht lesbar.
typedef Windbild = ({List<J> stationen, String? zeit, Windfeld? feld, MemoryImage? flaeche});

/// Herkunft des Winds zur gewählten Zeit: Messzeit ([stand] null) oder Ende der Prognosestunde mit ihrem Stand
typedef Windangabe = ({String zeit, String? stand, bool veraltet});

/// Entpacktes Bild, solange es gebraucht wird. Der Zuhörer hält es im Speicher, damit die Karte es ohne Lücke zeigt.
class Wetterbild {
  Wetterbild(Uint8List daten) : bild = MemoryImage(daten);
  final MemoryImage bild;
  ImageStream? _strom;
  ImageStreamListener? _hoerer;
  Completer<bool>? _fertig;

  Future<bool> entpacken() {
    final fertig = _fertig = Completer<bool>();
    final h = _hoerer = ImageStreamListener((i, _) {
      i.dispose();
      if (!fertig.isCompleted) fertig.complete(true);
    }, onError: (_, _) {
      if (!fertig.isCompleted) fertig.complete(false);
    });
    _strom = bild.resolve(ImageConfiguration.empty)..addListener(h);
    return fertig.future;
  }

  void freigeben() {
    if (_hoerer case final h?) _strom?.removeListener(h);
    _hoerer = null;
    if (_fertig case final f? when !f.isCompleted) f.complete(false);
    unawaited(bild.evict());
  }
}

class Wetterstand extends ChangeNotifier {
  Wetterstand(this.api, {this.sichtbar = _immer, this.uhr = DateTime.now, this.entpacken = _entpacken});
  static bool _immer() => true;
  static Future<bool> _entpacken(Wetterbild b) => b.entpacken();

  final Api api;

  /// App im Vordergrund: sonst keine Abfragen
  final bool Function() sichtbar;
  final DateTime Function() uhr;
  final Future<bool> Function(Wetterbild) entpacken;

  // ---- Wahl dieses Geräts; anfangs ist nichts eingeblendet ----
  SharedPreferences? _sp;
  Set<String> an = {};
  int deckkraft = wetterDeckkraft(null);

  void wahlLaden(SharedPreferences p) {
    _sp = p;
    an = {for (final a in p.getStringList('wt_an') ?? const <String>[]) if (wetterArten.contains(a)) a};
    deckkraft = wetterDeckkraft(p.getInt('wt_deckkraft'));
  }

  void umschalten(String art) {
    final neu = {...an};
    if (!neu.remove(art)) neu.add(art);
    an = neu;
    _sp?.setStringList('wt_an', an.toList());
    if (an.isEmpty) schliessen();
    _melden();
    unawaited(_fragen());
    _windJetztLaden();
    // Wind in der offenen Leiste eingeblendet: Seine Prognose fehlt noch
    if (offen && an.contains('wind') && !_verlaufMitWind) unawaited(_verlaufLaden());
    _ladenWasFehlt();
  }

  void deckkraftSetzen(num v) {
    deckkraft = wetterDeckkraft(v);
    _sp?.setInt('wt_deckkraft', deckkraft);
    _melden();
  }

  // ---- Zugang ----
  String? _quelle;
  int? _einsatz;
  bool _erwartet = false, _gesperrt = false, _gefragt = false, _zu = false;

  /// Zählt bei jedem Wechsel der Quelle hoch; späte Antworten der alten fallen weg.
  int _runde = 0;

  /// Was die Karte zeigt: ein Einsatz, ohne Einsatz die Übersicht ([einsatz] null), oder kein Wetter ([quelle] null, z. B. alter Server).
  /// [erwartet] = die Funktion ist bekanntermassen eingeschaltet, der Abschnitt «Wetter» steht schon vor der ersten Antwort.
  void quelleSetzen(String? quelle, {int? einsatz, bool erwartet = false}) {
    if (_zu) return;
    _erwartet = erwartet;
    if (quelle == _quelle) return;
    _quelle = quelle;
    _einsatz = einsatz;
    _runde++;
    _takt?.cancel();
    _laufend.clear();
    _offenSetzen(false);
    _ortZu();
    lage = _windJetzt = null;
    _windGefragt = false;
    _gesperrt = _gefragt = false;
    _bilderWeg();
    _melden();
    unawaited(_fragen());
  }

  Map<String, String> get _q => {if (_einsatz != null) 'inc': '$_einsatz'};

  /// Angebotene Ebenen; leer = der Abschnitt «Wetter» fehlt
  List<String> get arten {
    if (_quelle == null || _gesperrt) return const [];
    final l = lage;
    if (l == null) return _erwartet ? wetterArten : const [];
    return [for (final a in wetterArten) if (jb(l['${a}An'])) a];
  }

  List<String> get aktiv => arten.where(an.contains).toList();
  bool get mitVerlauf => arten.any((a) => a != 'blitze');

  /// Was «Wetter am Einsatzort» anbietet
  List<String> get ortArten => _einsatz == null ? const [] : arten.where((a) => a != 'blitze').toList();
  bool get mitOrt => ortArten.isNotEmpty;

  // ---- Aktuelle Lage ----
  J? lage, _windJetzt;
  bool _windGefragt = false;
  Timer? _takt, _uhrtakt;

  List<J> get stufen => jl(lage?['stufen']);
  List<J> get windstufen => jl(lage?['windstufen']);

  List<Ebenenstand> get staende {
    final jetzt = uhr();
    return [
      for (final a in arten)
        () {
          final zeit = (a == 'wind' ? _windJetzt : lage)?[a == 'wind' ? 'zeit' : '${a}Zeit'] as String?, f = wetterFrische(a, zeit, jetzt);
          final laedt = !_gefragt || jb(lage?['laedt']) || a == 'wind' && lage?['windZeit'] != null && !_windGefragt;
          return (art: a, zeit: zeit, minuten: wetterZeit(zeit) == null ? null : alter(zeit!), frische: f, laedt: f == Frische.keine && laedt);
        }(),
    ];
  }

  /// Alter eines Zeitpunkts in Minuten
  int alter(String zeit) => (uhr().difference(wetterZeit(zeit)!).inSeconds / 60).round().clamp(0, 1 << 30);

  /// Minuten bis zu einem Zeitpunkt
  int bis(String zeit) => (wetterZeit(zeit)!.difference(uhr()).inSeconds / 60).round().clamp(0, 1 << 30);

  /// Das Fenster «Ansicht» ist offen: Stand holen, auch wenn noch nichts eingeblendet ist
  void gebraucht() {
    if (lage == null && !_gesperrt) unawaited(_lageLaden());
  }

  /// Wieder im Vordergrund
  void erwacht() {
    _melden();
    unawaited(_fragen());
  }

  Future<void> _fragen() async {
    _takt?.cancel();
    if (_zu || _quelle == null || an.isEmpty) {
      _uhrtakt?.cancel();
      _uhrtakt = null;
      return;
    }
    // Zeit und «veraltet» laufen auch ohne neue Antwort weiter
    _uhrtakt ??= Timer.periodic(const Duration(seconds: 15), (_) => sichtbar() ? _melden() : null);
    final r = _runde;
    if (sichtbar()) await _lageLaden();
    if (_zu || r != _runde || an.isEmpty) return;
    _takt?.cancel();
    _takt = Timer(jb(lage?['laedt']) ? _nachfragenLaedt : _nachfragen, () => unawaited(_fragen()));
  }

  Future<void> _lageLaden() async {
    if (_quelle == null || !_laufend.add('lage')) return;
    final r = _runde;
    J? neu;
    var gesperrt = false;
    try {
      neu = await api.call('wetter', query: _q);
    } on ApiError catch (e) {
      // Funktion, Modul oder Endpunkt gibt es hier nicht. Sonst bleibt der letzte Stand und wird mit der Zeit als veraltet angeschrieben.
      gesperrt = const {403, 404, 501}.contains(e.status);
    } catch (_) {}
    if (_zu || r != _runde) return;
    _laufend.remove('lage');
    _gefragt = true;
    if (neu != null) {
      lage = neu;
      _gesperrt = false;
    } else if (gesperrt) {
      _gesperrt = true;
      _offenSetzen(false);
    }
    if (!offen) _bilderWeg(ausser: _aktuell);
    // Auch ohne neue Messung: Der letzte Abruf des Winds kann fehlgeschlagen sein
    _windJetztLaden();
    _ladenWasFehlt();
    _melden();
  }

  /// Neuster Wind, sobald die Lage einen neueren kennt; nach einem Fehlschlag mit der nächsten Lage wieder
  Future<void> _windJetztLaden() async {
    final neuste = wetterZeit(lage?['windZeit']), da = wetterZeit(_windJetzt?['zeit']);
    if (_zu || !aktiv.contains('wind') || neuste == null || da != null && !da.isBefore(neuste) || !_laufend.add('wind')) return;
    final r = _runde;
    J? w;
    try {
      w = await api.call('wetter/wind', query: _q);
    } catch (_) {}
    if (_zu || r != _runde) return;
    _laufend.remove('wind');
    _windGefragt = true;
    if (wetterZeit(w?['zeit']) != null) _windJetzt = w;
    _melden();
  }

  // ---- Verlauf und Prognose ----
  bool offen = false, spielt = false;
  J? verlauf;

  /// Gewählte Zeit statt Stelle: Beim Umschalten einer Ebene ändern sich die Zeitpunkte.
  String? _zeit;
  bool _verlaufMitWind = false;
  int _verlaufFrage = 0;
  DateTime _bedient = DateTime(2000), _bildSeit = DateTime(2000);
  Timer? _ticker;
  List<Wetterzeit>? _zeiten;

  List<Wetterzeit> get zeiten => _zeiten ??= wetterzeiten(
      switch (verlauf) {
        null => null,
        final v => {...v, if (!an.contains('regen')) ...const {'berechnet': [], 'prognose': []}, if (!an.contains('wind')) 'windprognose': const []},
      },
      (lage?['regenZeit'] ?? lage?['windZeit']) as String?);
  bool get verlaufLaedt => offen && (verlauf == null || jb(verlauf!['laedt']));
  bool hat(Zeitart art) => zeiten.any((z) => z.art == art);

  /// Gewählter Zeitpunkt der Leiste; null = aktuelle Lage
  Wetterzeit? get gewaehlt => offen && _zeit != null ? zeiten.where((z) => z.zeit == _zeit).firstOrNull : null;
  String? get prognoseStand => verlauf?['prognoseStand'] as String?;
  bool get prognoseVeraltet => _zuAlt(prognoseStand);
  bool _zuAlt(String? stand) => wetterZeit(stand) != null && uhr().difference(wetterZeit(stand)!) > _prognoseVeraltet;

  /// Ob die Regenprognose die gewählte Stunde kennt; beim Wind kann eine mehr dabei sein
  bool get mitRegenprognose => switch (gewaehlt) { final z? => z.art == Zeitart.prognose && an.contains('regen') && _hatRegen(z), _ => false };
  bool _hatRegen(Wetterzeit z) => z.art != Zeitart.prognose || (verlauf?['prognose'] as List? ?? const []).contains(z.zeit);

  bool get windprognoseDa => (verlauf?['windprognose'] as List? ?? const []).isNotEmpty;
  Windangabe? get windangabe {
    final z = gewaehlt;
    if (z == null || !aktiv.contains('wind')) return null;
    if (z.art == Zeitart.gemessen) {
      final zeit = _windlagen[windmesszeit(z.zeit)]?['zeit'];
      return zeit == null ? null : (zeit: '$zeit', stand: null, veraltet: false);
    }
    final bis = windstunde(verlauf, z.zeit), stand = verlauf?['windprognoseStand'] as String?;
    return bis == null || stand == null ? null : (zeit: bis, stand: stand, veraltet: _zuAlt(stand));
  }

  /// Bild, Blitze und Wind des gewählten Zeitpunkts: lädt noch, fehlt oder ist da
  Bildzustand get bildzustand {
    final z = gewaehlt;
    return z == null ? Bildzustand.da : _zustand(z);
  }

  Bildzustand _zustand(Wetterzeit z) {
    final regen = aktiv.contains('regen'), blitze = aktiv.contains('blitze') && z.art == Zeitart.gemessen, wind = aktiv.contains('wind');
    Bildzustand bild(String n) => _fehlt.contains(n) ? Bildzustand.fehlt : _entpackt.containsKey(n) && _bereit.contains(n) ? Bildzustand.da : Bildzustand.laedt;
    Bildzustand wert(Map<String, Object?> m, String k) => !m.containsKey(k) ? Bildzustand.laedt : m[k] == null ? Bildzustand.fehlt : Bildzustand.da;
    final stunde = wind && z.art != Zeitart.gemessen ? windstunde(verlauf, z.zeit) : null;
    final teile = [
      if (regen) _hatRegen(z) ? bild(_name(z)) : Bildzustand.fehlt,
      if (blitze) wert(_blitze, z.zeit),
      if (wind)
        if (z.art == Zeitart.gemessen)
          wert(_windlagen, windmesszeit(z.zeit))
        else if (stunde == null)
          Bildzustand.fehlt
        else ...[
          wert(_windfelder, stunde),
          if (!regen) bild(_flaeche(stunde)),
        ],
    ];
    if (teile.contains(Bildzustand.laedt)) return Bildzustand.laedt;
    return teile.isNotEmpty && teile.every((t) => t == Bildzustand.fehlt) ? Bildzustand.fehlt : Bildzustand.da;
  }

  void oeffnen() {
    if (!mitVerlauf) return;
    if (aktiv.isEmpty) umschalten(arten.contains('regen') ? 'regen' : 'wind');
    _ortZu();
    _bedient = uhr();
    _offenSetzen(true);
    _melden();
    unawaited(_verlaufLaden());
  }

  void schliessen() {
    if (!offen) return;
    _offenSetzen(false);
    _bilderWeg(ausser: _aktuell);
    _ladenWasFehlt();
    _melden();
  }

  void _offenSetzen(bool v) {
    offen = v;
    spielt = _verlaufMitWind = false;
    _zeit = null;
    verlauf = null;
    _ticker?.cancel();
    _ticker = v ? Timer.periodic(const Duration(milliseconds: 150), (_) => _ticken()) : null;
  }

  void waehlen(num versatz) => _stellen(naechsterIndex(zeiten, versatz));

  void _stellen(int i) {
    _bedient = uhr();
    spielt = false;
    _zeit = i < 0 ? null : zeiten.elementAtOrNull(i)?.zeit;
    _ladenWasFehlt();
    _melden();
  }

  /// Weiter ab der gezeigten Stelle, anfangs ab der aktuellen Lage; nur vom Ende geht es an den Anfang
  void abspielen() {
    _bedient = uhr();
    if (spielt) {
      spielt = false;
    } else if (zeiten.isNotEmpty) {
      if (_stelle >= zeiten.length - 1) _zeit = zeiten.first.zeit;
      _bildSeit = uhr();
      spielt = true;
      _ladenWasFehlt();
    }
    _melden();
  }

  /// Stelle in der Leiste; ohne Wahl die neuste Messung
  int get _stelle => switch (gewaehlt) { final z? => zeiten.indexOf(z), _ => naechsterIndex(zeiten, 0) };

  void _ticken() {
    final jetzt = uhr();
    if (jetzt.difference(_bedient) > _ruhe) return schliessen();
    if (!spielt) return;
    // Weiter erst, wenn das Bild da ist und lange genug stand
    if (bildzustand == Bildzustand.laedt) {
      _bildSeit = jetzt;
    } else if (jetzt.difference(_bildSeit) >= _bilddauer) {
      _bildSeit = jetzt;
      final naechster = _stelle + 1;
      if (naechster < zeiten.length) {
        _zeit = zeiten[naechster].zeit;
      } else {
        spielt = false;
      }
      _ladenWasFehlt();
      _melden();
    }
  }

  Future<void> _verlaufLaden() async {
    final r = _runde, frage = ++_verlaufFrage;
    _verlaufMitWind = _verlaufMitWind || an.contains('wind');
    J? neu;
    try {
      // Die Windprognose kommt nur auf Verlangen: Der Server muss sie dafür erst holen
      neu = await api.call('wetter/verlauf', query: {..._q, if (_verlaufMitWind) 'wind': '1'});
    } catch (_) {}
    if (_zu || r != _runde || !offen || frage != _verlaufFrage) return;
    if (neu != null || verlauf == null) verlauf = neu ?? const {'laedt': false};
    _zeiten = null;
    // Kommt Berechnung oder Prognose nach, bleibt der gewählte Zeitpunkt
    if (_zeit != null && gewaehlt == null) {
      _zeit = null;
      spielt = false;
    }
    if (neu != null && jb(neu['laedt'])) {
      Timer(_nachladen, () {
        if (!_zu && r == _runde && offen && frage == _verlaufFrage) unawaited(_verlaufLaden());
      });
    }
    _ladenWasFehlt();
    _melden();
  }

  // ---- Bilder ----
  final _daten = <String, Uint8List>{};
  final _fehlt = <String>{}, _bereit = <String>{}, _laufend = <String>{};
  final _entpackt = <String, Wetterbild>{};
  final _blitze = <String, List<J>?>{};

  /// Wind früherer Messzeiten und der Prognosestunden; null = gibt es nicht
  final _windlagen = <String, J?>{};
  final _windfelder = <String, Windfeld?>{};

  /// Name der Fläche der Windprognose unter den Bildern
  static String _flaeche(String stunde) => 'wind $stunde';
  static String _name(Wetterzeit z) => '${z.art.name} ${z.zeit} ${z.stand ?? ''}';

  Wetterzeit? get _aktuell => switch (lage?['regenZeit']) { final String z => (zeit: z, art: Zeitart.gemessen, stand: null, versatz: 0), _ => null };

  /// Bild der aktuellen Lage bzw. des gewählten Zeitpunkts holen, beim Abspielen dazu die nächsten; übrige wieder einpacken
  void _ladenWasFehlt() {
    _zeiten = null;
    if (_zu || aktiv.isEmpty) return;
    final regen = aktiv.contains('regen'), wind = aktiv.contains('wind'), g = gewaehlt;
    final soll = [?g ?? _aktuell, if (spielt) ...zeiten.skip(_stelle + 1).take(_voraus)];
    String? stunde(Wetterzeit z) => wind && z.art != Zeitart.gemessen ? windstunde(verlauf, z.zeit) : null;
    final namen = {
      for (final z in [...soll, ?_aktuell]) ...[
        _name(z),
        if (stunde(z) case final h? when !regen) _flaeche(h),
      ],
    };
    for (final k in _entpackt.keys.where((k) => !namen.contains(k)).toList()) {
      _entpackt.remove(k)!.freigeben();
      _bereit.remove(k);
    }
    for (final z in soll) {
      if (regen && _hatRegen(z)) {
        unawaited(_bildLaden(_name(z), 'wetter/regen', {'zeit': z.zeit, if (z.art == Zeitart.prognose) 'prognose': '1', 'stand': ?z.stand}));
      }
      if (!offen || g == null && !spielt) continue;
      if (z.art == Zeitart.gemessen) {
        if (aktiv.contains('blitze')) unawaited(_werteLaden(_blitze, 'wetter/blitze', z.zeit, (j) => jl(j['blitze'])));
        if (wind) unawaited(_werteLaden(_windlagen, 'wetter/wind', windmesszeit(z.zeit), (j) => j));
      } else if (stunde(z) case final h?) {
        unawaited(_werteLaden(_windfelder, 'wetter/wind/prognose', h, Windfeld.aus));
        if (!regen) unawaited(_bildLaden(_flaeche(h), 'wetter/wind/bild', {'zeit': h}));
      }
    }
  }

  Future<void> _bildLaden(String n, String route, Map<String, String> q) async {
    final r = _runde;
    if (_entpackt.containsKey(n) || _fehlt.contains(n) || !_laufend.add(n)) return;
    var daten = _daten[n];
    try {
      daten ??= Uint8List.fromList((await api.datei(route, {..._q, ...q})).daten);
    } catch (_) {}
    if (_zu || r != _runde) return;
    if (daten != null) {
      _daten[n] = daten;
      final b = _entpackt[n] = Wetterbild(daten);
      final gut = await entpacken(b);
      if (_zu || r != _runde) return;
      _laufend.remove(n);
      // Inzwischen freigegeben; vielleicht braucht es die Karte schon wieder
      if (!identical(_entpackt[n], b)) return _ladenWasFehlt();
      if (gut) {
        _bereit.add(n);
        return _melden();
      }
      _entpackt.remove(n)!.freigeben();
      _daten.remove(n);
    }
    _laufend.remove(n);
    // Bei der aktuellen Lage versucht es die nächste Abfrage wieder
    if (offen) _fehlt.add(n);
    _melden();
  }

  /// Blitze, Messung oder Prognose des Winds zu einem Zeitpunkt
  Future<void> _werteLaden<T>(Map<String, T?> ziel, String route, String zeit, T? Function(J) lesen) async {
    final r = _runde;
    if (ziel.containsKey(zeit) || !_laufend.add('$route $zeit')) return;
    T? wert;
    try {
      wert = lesen(await api.call(route, query: {..._q, 'zeit': zeit}));
    } catch (_) {}
    if (_zu || r != _runde) return;
    _laufend.remove('$route $zeit');
    if (!offen) return;
    ziel[zeit] = wert;
    _melden();
  }

  /// Alle Bilder ausser dem genannten freigeben; Fehlendes darf es danach wieder versuchen
  void _bilderWeg({Wetterzeit? ausser}) {
    final n = ausser == null ? null : _name(ausser);
    for (final k in _entpackt.keys.where((k) => k != n).toList()) {
      _entpackt.remove(k)!.freigeben();
      _bereit.remove(k);
    }
    _daten.removeWhere((k, _) => k != n);
    _fehlt.clear();
    _blitze.clear();
    _windlagen.clear();
    _windfelder.clear();
  }

  // ---- Was die Karte zeigt: die aktuelle Lage oder der Zeitpunkt der Leiste ----
  bool _zeigen(String art) => aktiv.contains(art) && (gewaehlt != null || staende.any((s) => s.art == art && s.frische != Frische.keine));

  MemoryImage? get regenbild {
    final z = gewaehlt ?? _aktuell;
    return z == null || !_zeigen('regen') ? null : _fertig(_name(z));
  }

  MemoryImage? _fertig(String n) => _bereit.contains(n) ? _entpackt[n]?.bild : null;

  Windbild? get wind {
    if (!_zeigen('wind')) return null;
    final z = gewaehlt;
    if (z == null || z.art == Zeitart.gemessen) {
      final w = z == null ? _windJetzt : _windlagen[windmesszeit(z.zeit)];
      return w == null ? null : (stationen: jl(w['stationen']), zeit: w['zeit'] as String?, feld: null, flaeche: null);
    }
    final h = windstunde(verlauf, z.zeit), feld = h == null ? null : _windfelder[h];
    return feld == null ? null : (stationen: const [], zeit: null, feld: feld, flaeche: aktiv.contains('regen') ? null : _fertig(_flaeche(h!)));
  }

  List<J> get blitze {
    if (!_zeigen('blitze')) return const [];
    final z = gewaehlt;
    if (z == null) return jl(lage?['blitze']);
    return z.art == Zeitart.gemessen ? _blitze[z.zeit] ?? const [] : const [];
  }

  // ---- Wetter am Einsatzort: [ort] gehört immer zu [ortArt] ----
  J? ort;
  String ortArt = 'regen';
  int _ortFrage = 0;
  Timer? _ortTakt;
  bool ortLaedt = false, ortFehler = false;
  bool get ortOffen => ort != null || ortLaedt || ortFehler;

  Future<void> ortOeffnen([String? art]) async {
    final a = art ?? ortArten.where(an.contains).firstOrNull ?? ortArten.firstOrNull;
    if (a == null || !ortArten.contains(a)) return;
    // Die Karte zeigt daneben wieder die aktuelle Lage
    schliessen();
    _ortZu();
    ortArt = a;
    ortLaedt = true;
    _melden();
    await _ortLaden(_ortFrage);
  }

  Future<void> _ortLaden(int frage) async {
    J? neu;
    try {
      neu = await api.call(ortArt == 'wind' ? 'wetter/ort/wind' : 'wetter/ort', query: _q);
    } catch (_) {}
    if (_zu || frage != _ortFrage) return;
    ortLaedt = false;
    ort = neu ?? ort;
    ortFehler = ort == null;
    // Die Windprognose kommt nach
    if (neu != null && jb(neu['laedt'])) _ortTakt = Timer(_nachladen, () => unawaited(_ortLaden(frage)));
    _melden();
  }

  void ortSchliessen() {
    _ortZu();
    _melden();
  }

  void _ortZu() {
    _ortFrage++;
    _ortTakt?.cancel();
    ort = null;
    ortLaedt = ortFehler = false;
  }

  void _melden() {
    _zeiten = null;
    if (!_zu) notifyListeners();
  }

  @override
  void dispose() {
    _zu = true;
    _runde++;
    _takt?.cancel();
    _uhrtakt?.cancel();
    _ticker?.cancel();
    _ortTakt?.cancel();
    _bilderWeg();
    super.dispose();
  }
}
