// Regen und Blitze auf der Karte (Gegenstück zu Wetterstand in wetterebenen.ts der Web-App): Wahl dieses Geräts, aktuelle Lage,
// «Verlauf und Prognose» und «Regen am Einsatzort». Die Karte zeigt nie ein anderes Bild als angeschrieben: Lädt es noch, bleibt sie leer.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api.dart';
import 'util.dart';
import 'wetter_regeln.dart';

/// Ohne Bedienung schliesst «Verlauf und Prognose», damit niemand ein anderes Bild für das aktuelle hält.
const _ruhe = Duration(minutes: 1);

/// So lange steht ein Bild beim Abspielen.
const _bilddauer = Duration(milliseconds: 450);
const _nachfragen = Duration(minutes: 1);

/// Lädt der Server noch, kommt die nächste Frage früher.
const _nachfragenLaedt = Duration(seconds: 5);
const _prognoseVeraltet = Duration(minutes: 180);

/// Nur so viele Bilder voraus sind entpackt: Ein Regenbild belegt entpackt ein Vielfaches der Datei.
const _voraus = 3;

/// Je Ebene Zeit und Zustand der aktuellen Lage
typedef Ebenenstand = ({String art, String? zeit, int? minuten, Frische frische, bool laedt});

enum Bildzustand { laedt, fehlt, da }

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
    ort = null;
    ortLaedt = ortFehler = false;
    lage = null;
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
  bool get mitVerlauf => arten.isNotEmpty && (lage == null || jb(lage!['regenAn']));
  bool get mitOrt => _einsatz != null;

  // ---- Aktuelle Lage ----
  J? lage;
  Timer? _takt, _uhrtakt;

  List<J> get stufen => jl(lage?['stufen']);

  List<Ebenenstand> get staende {
    final jetzt = uhr();
    return [
      for (final a in arten)
        () {
          final zeit = lage?['${a}Zeit'] as String?, f = wetterFrische(a, zeit, jetzt);
          return (art: a, zeit: zeit, minuten: wetterZeit(zeit) == null ? null : alter(zeit!), frische: f, laedt: f == Frische.keine && (!_gefragt || jb(lage?['laedt'])));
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
    _ladenWasFehlt();
    _melden();
  }

  // ---- Verlauf und Prognose ----
  bool offen = false, spielt = false;
  J? verlauf;
  int? _index;
  DateTime _bedient = DateTime(2000), _bildSeit = DateTime(2000);
  Timer? _ticker;
  List<Wetterzeit>? _zeiten;

  List<Wetterzeit> get zeiten => _zeiten ??= wetterzeiten(verlauf, lage?['regenZeit'] as String?).where((z) => z.art == Zeitart.gemessen || an.contains('regen')).toList();
  bool get verlaufLaedt => offen && (verlauf == null || jb(verlauf!['laedt']));
  bool hat(Zeitart art) => zeiten.any((z) => z.art == art);

  /// Gewählter Zeitpunkt der Leiste; null = aktuelle Lage
  Wetterzeit? get gewaehlt => offen && _index != null ? zeiten.elementAtOrNull(_index!) : null;
  String? get prognoseStand => verlauf?['prognoseStand'] as String?;
  bool get prognoseVeraltet => wetterZeit(prognoseStand) != null && uhr().difference(wetterZeit(prognoseStand)!) > _prognoseVeraltet;

  /// Bild oder Blitze des gewählten Zeitpunkts: lädt noch, fehlt oder ist da
  Bildzustand get bildzustand {
    final z = gewaehlt;
    return z == null ? Bildzustand.da : _zustand(z);
  }

  Bildzustand _zustand(Wetterzeit z) {
    final regen = aktiv.contains('regen'), blitze = aktiv.contains('blitze') && z.art == Zeitart.gemessen, n = _name(z);
    final teile = [
      if (regen) _fehlt.contains(n) ? Bildzustand.fehlt : _entpackt.containsKey(n) && _bereit.contains(n) ? Bildzustand.da : Bildzustand.laedt,
      if (blitze) !_blitze.containsKey(z.zeit) ? Bildzustand.laedt : _blitze[z.zeit] == null ? Bildzustand.fehlt : Bildzustand.da,
    ];
    if (teile.contains(Bildzustand.laedt)) return Bildzustand.laedt;
    return teile.isNotEmpty && teile.every((t) => t == Bildzustand.fehlt) ? Bildzustand.fehlt : Bildzustand.da;
  }

  void oeffnen() {
    if (!mitVerlauf) return;
    if (aktiv.isEmpty) umschalten('regen');
    ortSchliessen();
    _bedient = uhr();
    _index = null;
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
    spielt = false;
    _index = null;
    verlauf = null;
    _ticker?.cancel();
    _ticker = v ? Timer.periodic(const Duration(milliseconds: 150), (_) => _ticken()) : null;
  }

  void waehlen(num versatz) => _stellen(naechsterIndex(zeiten, versatz));

  void _stellen(int i) {
    _bedient = uhr();
    spielt = false;
    _index = i >= 0 && i < zeiten.length ? i : null;
    _ladenWasFehlt();
    _melden();
  }

  /// Weiter ab der gezeigten Stelle, anfangs ab der aktuellen Lage; nur vom Ende geht es an den Anfang
  void abspielen() {
    _bedient = uhr();
    if (spielt) {
      spielt = false;
    } else if (zeiten.isNotEmpty) {
      if (_stelle >= zeiten.length - 1) _index = 0;
      _bildSeit = uhr();
      spielt = true;
      _ladenWasFehlt();
    }
    _melden();
  }

  /// Stelle in der Leiste; ohne Wahl die neuste Messung
  int get _stelle => _index ?? naechsterIndex(zeiten, 0);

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
        _index = naechster;
      } else {
        spielt = false;
      }
      _ladenWasFehlt();
      _melden();
    }
  }

  Future<void> _verlaufLaden() async {
    final r = _runde;
    J? neu;
    try {
      neu = await api.call('wetter/verlauf', query: _q);
    } catch (_) {}
    if (_zu || r != _runde || !offen) return;
    final vorher = gewaehlt;
    if (neu != null || verlauf == null) verlauf = neu ?? const {'laedt': false};
    _zeiten = null;
    if (vorher != null) {
      // Berechnung oder Prognose kam nach: Der gewählte Zeitpunkt bleibt
      final i = zeiten.indexWhere((z) => z.zeit == vorher.zeit && z.art == vorher.art);
      _index = i < 0 ? null : i;
      if (i < 0) spielt = false;
    }
    if (neu != null && jb(neu['laedt'])) {
      Timer(const Duration(seconds: 3), () {
        if (!_zu && r == _runde && offen) unawaited(_verlaufLaden());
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

  static String _name(Wetterzeit z) => '${z.art.name} ${z.zeit} ${z.stand ?? ''}';

  Wetterzeit? get _aktuell => switch (lage?['regenZeit']) { final String z => (zeit: z, art: Zeitart.gemessen, stand: null, versatz: 0), _ => null };

  /// Bild der aktuellen Lage bzw. des gewählten Zeitpunkts holen, beim Abspielen dazu die nächsten; übrige wieder einpacken
  void _ladenWasFehlt() {
    _zeiten = null;
    if (_zu || aktiv.isEmpty) return;
    final regen = aktiv.contains('regen'), g = gewaehlt;
    final soll = [?g ?? _aktuell, if (spielt) ...zeiten.skip(_stelle + 1).take(_voraus)];
    final namen = {for (final z in [...soll, ?_aktuell]) _name(z)};
    for (final k in _entpackt.keys.where((k) => !namen.contains(k)).toList()) {
      _entpackt.remove(k)!.freigeben();
      _bereit.remove(k);
    }
    for (final z in soll) {
      if (regen) unawaited(_bildLaden(z));
      if (offen && z.art == Zeitart.gemessen && aktiv.contains('blitze') && (g != null || spielt)) unawaited(_blitzeLaden(z.zeit));
    }
  }

  Future<void> _bildLaden(Wetterzeit z) async {
    final n = _name(z), r = _runde;
    if (_entpackt.containsKey(n) || _fehlt.contains(n) || !_laufend.add(n)) return;
    var daten = _daten[n];
    try {
      daten ??= Uint8List.fromList((await api.datei('wetter/regen', {..._q, 'zeit': z.zeit, if (z.art == Zeitart.prognose) 'prognose': '1', 'stand': ?z.stand})).daten);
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

  Future<void> _blitzeLaden(String zeit) async {
    final r = _runde;
    if (_blitze.containsKey(zeit) || !_laufend.add('blitze $zeit')) return;
    List<J>? b;
    try {
      b = jl((await api.call('wetter/blitze', query: {..._q, 'zeit': zeit}))['blitze']);
    } catch (_) {}
    if (_zu || r != _runde) return;
    _laufend.remove('blitze $zeit');
    if (!offen) return;
    _blitze[zeit] = b;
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
  }

  // ---- Was die Karte zeigt: die aktuelle Lage oder der Zeitpunkt der Leiste ----
  bool _zeigen(String art) => aktiv.contains(art) && (gewaehlt != null || staende.any((s) => s.art == art && s.frische != Frische.keine));

  MemoryImage? get regenbild {
    final z = gewaehlt ?? _aktuell;
    if (z == null || !_zeigen('regen')) return null;
    final n = _name(z);
    return _bereit.contains(n) ? _entpackt[n]?.bild : null;
  }

  List<J> get blitze {
    if (!_zeigen('blitze')) return const [];
    final z = gewaehlt;
    if (z == null) return jl(lage?['blitze']);
    return z.art == Zeitart.gemessen ? _blitze[z.zeit] ?? const [] : const [];
  }

  // ---- Regen am Einsatzort ----
  J? ort;
  bool ortLaedt = false, ortFehler = false;
  bool get ortOffen => ort != null || ortLaedt || ortFehler;

  Future<void> ortOeffnen() async {
    if (!mitOrt) return;
    // Die Karte zeigt daneben wieder die aktuelle Lage
    schliessen();
    ort = null;
    ortFehler = false;
    ortLaedt = true;
    _melden();
    final r = _runde;
    J? neu;
    try {
      neu = await api.call('wetter/ort', query: _q);
    } catch (_) {}
    if (_zu || r != _runde || !ortLaedt) return;
    ortLaedt = false;
    ort = neu;
    ortFehler = neu == null;
    _melden();
  }

  void ortSchliessen() {
    ort = null;
    ortLaedt = ortFehler = false;
    _melden();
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
    _bilderWeg();
    super.dispose();
  }
}
