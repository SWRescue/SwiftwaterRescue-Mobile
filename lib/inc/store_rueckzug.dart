// Zustand der nativen Einsatz-App: Rückzugsalarm «Alle aus dem Wasser» bzw. «Gebiet räumen». Teil von store.dart.
// Der Alarm kommt mit jedem Stand (st.rz) und klingelt, bis die Person geantwortet hat. Die Antwort gilt auf dem Gerät sofort und
// geht im Funkloch über die Warteschlange hinaus; bis der Server sie kennt, ergänzt rzMitAntwort den Stand.
part of 'store.dart';

/// So oft beginnt der Ton von vorn: Der Weckton von Android endet nach 5 min, der Ton von iOS nach höchstens 30 s
final _rzTonS = Platform.isIOS ? 30 : 240;

extension IncRueckzug on IncStore {
  /// Kennt der Server den Rückzugsalarm?
  bool get rzDa => inc != null && (st?.containsKey('rz') ?? false);

  /// Laufender Alarm, der eigene Stand mit der Antwort dieses Geräts
  J? get rz {
    final r = inc != null && st?['rz'] is Map ? jm(st!['rz']) : null, l = _rzLokal;
    if (r == null || r['me'] is! Map) return r;
    return {...r, 'me': rzMitAntwort(jm(r['me']), js(r['art']), l != null && l.$1 == ji(r['id']) ? l.$2 : null)};
  }

  J? get rzIch => joined && rz?['me'] is Map ? jm(rz!['me']) : null;

  /// Es fehlt eine Antwort: noch keine gegeben, oder die Einsatzleitung alarmiert nochmals
  bool get rzOffen {
    final m = rzIch;
    return m != null && !jb(m['ok']) && (m['st'] == 'keine' || _rzErneut);
  }

  /// In der Ansicht «Anfahrt» steht der Alarm als oberste Gefahr statt im Vollbild, ebenso auf dem Fahrzeugdisplay
  bool get rzInAnfahrt => rzOffen && jb(rzIch!['way']) && (anfZeigen || auto);
  bool get rzVollbild => rzOffen && !(jb(rzIch!['way']) && anfZeigen);

  /// Fenster der Einsatzleitung
  bool get rzLeitung => rzDa && canManage;

  /// Antwort auf diesem Gerät, die noch auf das Netz wartet
  bool get rzWartet => _rzLokal != null && (_rzNoteWartet || ausgang.eintraege.any((e) => e.art == rzArt));

  // ---------- Stand ----------
  /// Vor jeder Abfrage: Antwort aus dem Knopf einer Meldung übernehmen. Rückgabe: Mit diesem Stand kennt der Server die Antwort.
  Future<bool> _rzVorher() async {
    if (demo) return _rzSendet == 0;
    final n = _rzGen, m = await RzMerker.laden(acc.id);
    if (_rzSendet > 0 || n != _rzGen) return false;
    if (m == null) return true;
    final wartet = m.fertig == null && await RzMerker.wartet(acc.id, m.id), unterwegs = wartet || await m.unterwegs(acc.id);
    if (_rzSendet > 0 || n != _rzGen) return false;
    final id = Ids.zahl(m.id);
    _rzNoteWartet = wartet;
    if (id != null && unterwegs) _rzLokal = (id, m.antwort);
    return !unterwegs;
  }

  /// Nach jedem Stand: klingeln, schweigen, Empfang melden
  void _rzPruefen({bool bekannt = false}) {
    if (bekannt && _rzSendet == 0 && _rzLokal != null) {
      _rzLokal = null;
      if (!demo) unawaited(RzMerker.vergessen(acc.id));
    }
    final r = rz, id = ji(r?['id']), alt = _rzId;
    if (id != alt) {
      _rzId = id;
      _rzErneut = false;
      rzFehler = null;
      if (alt != null) {
        _rzRuhe(alt);
        // eine andere Art löst den laufenden Alarm ab; mit dem Einsatz endet er ohne eigene Meldung
        if (id == null && inc != null && ji(inc!['id']) == _rzInc) {
          notify('Rückzug aufgehoben', 'Der Rückzugsalarm ist aufgehoben. Weiter nach Anweisung der Einsatzleitung.', rzEndeTag(alt), 'normal');
        }
      }
      _rzInc = ji(inc?['id']);
    }
    if (rzOffen) {
      _rzKlingeln();
    } else if (id != null) {
      _rzRuhe(id);
    }
    final m = rzIch;
    if (id != null && m != null && !jb(m['dl']) && _rzZugestellt != id) unawaited(_rzEmpfang(id));
    final w = ji(st?['rz_inc']);
    if (w != null && w != ji(inc?['id'])) unawaited(setSel(w)); // Alarm im eigenen Einsatz, während ein anderer angezeigt wird
  }

  /// «Zugestellt» trennt für die Einsatzleitung «kein Empfang» von «keine Antwort», unabhängig von der Einstellung der Organisation
  Future<void> _rzEmpfang(int id) async {
    _rzZugestellt = id;
    try {
      await api.call('incident/rz/answer', body: {'id': id, 'answer': rzZugestellt});
    } catch (e) {
      if (voruebergehend(e) && _rzZugestellt == id) _rzZugestellt = null; // beim nächsten Stand nochmals
    }
  }

  // ---------- Ton ----------
  void _rzKlingeln() {
    final k = '$_rzId:$_rzErneutN:$rzInAnfahrt';
    if (_rzTonFuer == k) return;
    _rzTonFuer = k;
    _rzStillFuer = '';
    _rzTonAb();
    if (rzInAnfahrt) {
      anfVorlesen('${tr(rzArtName[rz!['art']] ?? '')}. ${rzText(rz!)} ${tr(rzAnfahrtHinweis)}', rang: vorRueckzug);
    }
    _rzUhr?.cancel();
    var s = 0;
    _rzUhr = Timer.periodic(const Duration(seconds: 2), (u) {
      if (closed || !rzOffen) return u.cancel();
      if (rzInAnfahrt || demo) return; // am Steuer einmal melden und vorlesen, das Demo klingelt nicht dauernd
      if (_visible && Platform.isIOS) HapticFeedback.vibrate(); // Android vibriert mit dem Weckton
      if ((s += 2) % _rzTonS == 0) _rzTonAb();
    });
  }

  /// Meldung des Geräts mit Weckton; dieselbe Kennung wie Push und Überwachung, also nie doppelt
  void _rzTonAb() {
    final r = rz, id = ji(r?['id']);
    if (r == null || id == null) return;
    final leise = demo || rzInAnfahrt, e = Ids.guid(inc?['id']), g = Ids.guid(id), titel = rzArtName[r['art']] ?? 'Rückzugsalarm';
    unawaited(() async {
      try {
        if (leise) await alarmStop();
        await showNote(acc.id, rzTag(id), demo ? 'DEMO – ${tr(titel)}' : titel, rzText(r), leise ? 'high' : 'crit',
            sub: acc.label, bezug: demo || e == null || g == null ? null : NoteBezug(e, rzArt, g));
        if (!rzOffen) await cancelNote(acc.id, rzTag(id)); // inzwischen geantwortet
      } catch (e) {
        debugPrint('Rückzugsalarm: $e');
      }
    }());
  }

  /// Beantwortet oder aufgehoben: Meldung schliessen und Ton aus. Ein anderer kritischer Alarm klingelt danach weiter.
  void _rzRuhe(int id) {
    if (_rzStillFuer == '$id:$_rzErneutN') return;
    _rzStillFuer = '$id:$_rzErneutN';
    _rzTonFuer = '';
    _rzUhr?.cancel();
    unawaited(() async {
      try {
        await cancelNote(acc.id, rzTag(id));
        final a = alarm;
        if (a != null && a.lvl == 'crit') await showNote(acc.id, a.key, demo ? 'DEMO – ${a.title}' : a.title, a.body, a.lvl, sub: acc.label, kind: a.kind, ksnd: a.ksnd);
      } catch (e) {
        debugPrint('Rückzugsalarm: $e');
      }
    }());
  }

  /// Weckton eines anderen Alarms beenden, ohne den Rückzugsalarm zum Schweigen zu bringen
  Future<void> _tonAus() async {
    await alarmStop();
    if (rzOffen) _rzTonAb();
  }

  /// Push zum Rückzugsalarm bei offener App: Er kommt auch nach «gesehen» wieder, wenn die Einsatzleitung nochmals alarmiert
  void _onRueckzug() {
    final v = rueckzugStand.value;
    if (v == null || v.$1 != acc.id || closed) return;
    final id = Ids.zahl(v.$2);
    if (id != null && id == _rzId && rzIch?['st'] != 'keine') {
      _rzErneut = true;
      _rzErneutN++;
      _rzPruefen();
      _changed();
    }
    unawaited(poll());
  }

  // ---------- Antworten ----------
  /// Zuerst auf dem Gerät: Der Ton hört sofort auf, das Senden darf dauern. [vorher] geht dem Senden voran (Notruf); scheitert es, gilt
  /// auch die Antwort nicht.
  Future<bool> rzAntwort(String antwort, {Future<bool> Function()? vorher}) async {
    final id = ji(rz?['id']); // auch aus dem gemerkten Stand ohne Netz
    if (id == null) return false;
    final g = demo ? null : Ids.guid(id);
    HapticFeedback.mediumImpact();
    _rzGen++;
    _rzSendet++;
    _rzLokal = (id, antwort);
    _rzErneut = false;
    rzFehler = null;
    _rzRuhe(id);
    _changed();
    if (g != null) await RzMerker.merken(acc.id, g, antwort);
    var ok = vorher == null || await vorher();
    final vorherFehler = ok ? null : letzterFehler;
    if (ok) {
      final r = await act('incident/rz/answer', {'id': id, 'answer': antwort}, null, true);
      ok = r != null || vorgemerkt;
      if (r != null && g != null) await RzMerker.erledigt(acc.id, g, antwort);
    }
    _rzSendet--;
    if (!ok && _rzLokal == (id, antwort)) await _rzAbgelehnt(vorherFehler ?? letzterFehler ?? 'Unerwarteter Fehler');
    if (!closed) _changed();
    return ok;
  }

  /// Notruf aus dem Rückzugsalarm: Er geht zuerst hinaus, der Alarm gilt damit als gesehen
  Future<bool> rzSos() => rzAntwort(rzGesehen, vorher: () async {
        await sosSend();
        return letzterFehler == null;
      });

  /// Der Server nimmt die Antwort nicht an: Der Alarm kommt mit dem Grund zurück
  Future<void> _rzAbgelehnt(String grund) async {
    _rzLokal = null;
    _rzStillFuer = '';
    if (!demo) await RzMerker.vergessen(acc.id);
    if (_rzId == null || closed) return;
    rzFehler = grund;
    toast('Antwort nicht angenommen: $grund', 'err');
    _rzPruefen();
  }

  // ---------- Einsatzleitung ----------
  Future<bool> rzAusloesen(String art, String grund, String? text) async => await act('incident/rz/start', {'art': art, 'grund': grund, 'text': text}, null, true) != null;
  Future<bool> rzBestaetigen(J p) async => await act('incident/rz/confirm', {'id': _rzId, 'person': p['id']}) != null;
  Future<bool> rzNochmals() async => await act('incident/rz/again', {'id': _rzId}, 'Alle, die noch fehlen, sind nochmals alarmiert.') != null;
  Future<bool> rzAufheben({bool auftraege = false}) async => await act('incident/rz/lift', {'id': _rzId, 'tasks': auftraege ? 1 : 0}) != null;
}
