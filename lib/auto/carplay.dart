// CarPlay: verbindet die Anzeige (auto_seiten.dart) mit den Vorlagen von Apple. Läuft in derselben Engine wie das Handyfenster, aber
// ohne es: Startet CarPlay die App allein, gibt es kein Bild und keinen Navigator, darum hängt hier nichts davon ab.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_carplay/flutter_carplay.dart';
import 'package:sw_sys/sw_sys.dart';

import '../accounts.dart';
import '../i18n.dart';
import '../inc/store.dart';
import '../monitor.dart' show prefs;
import '../sprache.dart';
import 'auto_modell.dart';
import 'auto_seiten.dart';
import 'auto_stand.dart';

/// CarPlay öffnet nur Apps, keine Webseiten: aus der Webadresse der Navigations-App ihr eigenes Schema, sonst Apple Karten
List<String> autoNaviUrls(String url) {
  final u = Uri.parse(url), q = u.queryParameters, ll = q['daddr'] ?? q['ll'] ?? q['destination'] ?? '';
  return [
    if (u.host == 'waze.com') 'waze://?ll=$ll&navigate=yes',
    if (u.host == 'www.google.com') 'comgooglemaps://?daddr=$ll&directionsmode=driving',
    'maps://?daddr=$ll&dirflg=d',
  ];
}

class CarPlay {
  CarPlay._();
  static final i = CarPlay._();

  FlutterCarplay? _plugin;
  late final _anzeige = AutoAnzeige(navi: _navi);
  IncStore? _s;
  Timer? _takt, _malen;
  DateTime _gemalt = DateTime(2000), _geladen = DateTime(2000);
  bool _verbindet = false, _malt = false;

  // Was gerade auf dem Display steht
  String _id = '', _stand = '';
  bool _liste = false;
  int _nr = 0; // Vorlagen von CarPlay behalten Titel und Art: Ändern sie sich, braucht es eine neue mit eigener Kennung

  void starten() {
    if (!Platform.isIOS || _plugin != null) return;
    try {
      _plugin = FlutterCarplay()..addListenerOnConnectionChange(_verbindung);
      _anzeige.addListener(_planen);
    } catch (e) {
      debugPrint('CarPlay: $e');
    }
  }

  void _verbindung(ConnectionStatusTypes st) {
    // Im Hintergrund (Navi im Vordergrund) bleibt CarPlay verbunden
    final an = st == ConnectionStatusTypes.connected || st == ConnectionStatusTypes.background;
    if (!an && st != ConnectionStatusTypes.disconnected) return;
    if (an == autoVerbunden.value) {
      if (an) _planen();
      return;
    }
    autoVerbunden.value = an;
    if (an) {
      unawaited(_verbunden());
    } else {
      _getrennt();
    }
  }

  Future<void> _verbunden() async {
    _id = _stand = '';
    autoFrage = _anzeige.frage;
    _takt?.cancel();
    _takt = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    _planen(); // sofort etwas zeigen, bevor der Stand geladen ist
    await I18n.load();
    await AutoEinstellungen.laden();
    if (_stimmeMoeglich) _anzeige.sprechen = _sprechen;
    await _kontoWaehlen();
    _planen();
  }

  void _getrennt() {
    _takt?.cancel();
    _malen?.cancel();
    _malen = null;
    autoFrage = null;
    _anzeige.trennen();
    _abgeben();
    unawaited(Vorleser.i.stopp());
  }

  void _abgeben() {
    final s = _s;
    _s = null;
    _anzeige.setStore(null);
    if (s == null) return;
    s.removeListener(_neu);
    s.autoSetzen(false);
    s.freigeben();
  }

  /// Konto wie beim Start der App: das offene bzw. zuletzt verwendete, sonst das einzige
  Future<void> _kontoWaehlen() async {
    if (_verbindet) return;
    _verbindet = true;
    try {
      final l = await Accounts.load(), last = await prefs.getString('last_acc');
      final a = l.where((x) => x.id == last).firstOrNull ?? (l.length == 1 ? l.first : null);
      if (!autoVerbunden.value) return;
      if (a == null || a.loggedOut || a.token.isEmpty) {
        // Nach einem Neustart gibt das Gerät die Zugangsdaten erst nach dem ersten Entsperren frei
        _anzeige.leerText = l.isEmpty ? 'Entsperre das Handy einmal oder melde dich dort an.' : 'Öffne am Handy die App und melde dich an.';
        return _abgeben();
      }
      if (_s?.acc.id == a.id && !_s!.closed && !_s!.unauth) return;
      _abgeben();
      final s = _s = IncStore.leihen(a);
      s.addListener(_neu);
      s.autoSetzen(AutoEinstellungen.i.nutzen);
      _anzeige.setStore(s);
      await s.start();
    } catch (e) {
      debugPrint('CarPlay: $e');
      _anzeige.leerText = 'Entsperre das Handy einmal oder melde dich dort an.';
    } finally {
      _verbindet = false;
    }
  }

  void _neu() {
    final s = _s;
    if (s == null) return;
    if (s.unauth || s.closed) return scheduleMicrotask(_abgeben);
    // Ohne das Modul bleibt am Handy alles, wie es ohne CarPlay wäre
    s.autoSetzen(AutoEinstellungen.i.nutzen && (s.me == null || s.autoOn));
    _anzeige.pruefen();
    _planen();
  }

  void _tick() {
    final t = DateTime.now();
    if (_s == null && t.second % 10 == 0) unawaited(_kontoWaehlen());
    // Am Handy ein anderes Konto geöffnet: folgen
    if (_s != null && t.second % 10 == 5) {
      unawaited(prefs.getString('last_acc').then((k) => k != null && k != _s?.acc.id ? _kontoWaehlen() : null));
    }
    if (_s != null && t.difference(_geladen) > const Duration(minutes: 2)) {
      _geladen = t;
      unawaited(_anzeige.nachladen());
    }
    _neu(); // Tempo, Uhrzeiten und ablaufende Hinweise
  }

  // ---------- Zeichnen ----------
  /// Höchstens einmal je Sekunde: CarPlay verwirft Vorlagen, die sich schneller ablösen
  void _planen() {
    if (!autoVerbunden.value || _malen != null) return;
    final seit = DateTime.now().difference(_gemalt), warten = const Duration(milliseconds: 900) - seit;
    _malen = Timer(warten.isNegative ? Duration.zero : warten, () {
      _malen = null;
      unawaited(_zeichnen());
    });
  }

  Future<void> _zeichnen() async {
    if (_malt) return _planen();
    final p = _plugin, x = _anzeige.seite();
    if (p == null || !autoVerbunden.value || (x.id == _id && x.stand == _stand)) return;
    _malt = true;
    _gemalt = DateTime.now();
    try {
      final gleich = x.id == _id && x.istListe == _liste && x.titel == _stand.split('\n').first;
      if (gleich) {
        final k = 'sw$_nr';
        if (x.istListe) {
          await p.updateListTemplateSections(elementId: k, sections: _abschnitte(x));
        } else {
          await p.updateInformationTemplateItems(elementId: k, items: _infos(x));
          await p.updateInformationTemplateActions(elementId: k, actions: _knoepfe(x));
        }
      } else {
        final k = 'sw${++_nr}';
        await FlutterCarplay.setRootTemplate(
            animated: false,
            rootTemplate: x.istListe
                ? CPListTemplate(id: k, title: x.titel, sections: _abschnitte(x))
                : CPInformationTemplate(id: k, title: x.titel, layout: CPInformationTemplateLayout.leading, informationItems: _infos(x), actions: _knoepfe(x)));
      }
      _id = x.id;
      _stand = x.stand;
      _liste = x.istListe;
    } catch (e) {
      debugPrint('CarPlay: $e');
      _id = ''; // beim nächsten Mal ganz neu
      _planen();
    } finally {
      _malt = false;
    }
    if (_anzeige.seite().stand != _stand) _planen();
  }

  List<CPListSection> _abschnitte(AutoSeite x) => [
        CPListSection(id: 'sw$_nr/liste', items: [
          for (final z in x.zeilen)
            CPListItem(
                id: 'sw$_nr/${z.id}',
                text: z.text,
                detailText: z.detail.isEmpty ? null : z.detail,
                onPress: z.tun == null
                    ? null
                    : (fertig, _) async {
                        fertig(); // das Rädchen von CarPlay nicht bis zur Antwort des Servers drehen lassen
                        await _tun(z.tun!);
                      }),
        ]),
      ];

  List<CPInformationItem> _infos(AutoSeite x) => [
        for (final (n, (a, b)) in x.infos.indexed.take(8)) CPInformationItem(id: 'sw$_nr/i$n', title: a, detail: b.isEmpty ? null : b),
      ];

  List<CPTextButton> _knoepfe(AutoSeite x) => [
        for (final k in x.knoepfe.take(3))
          CPTextButton(
              id: 'sw$_nr/${k.id}',
              title: k.text,
              textstyle: switch (k.art) { AutoArt.bestaetigen => CPTextButtonStyle.confirm, AutoArt.abbrechen => CPTextButtonStyle.cancel, _ => CPTextButtonStyle.normal },
              onPress: () => _tun(k.tun)),
      ];

  Future<void> _tun(AutoTun f) async {
    try {
      await f();
    } catch (e) {
      debugPrint('CarPlay: $e');
    }
    _planen();
  }

  // ---------- Navigation und Stimme ----------
  Future<bool> _navi(String url) async {
    try {
      for (final u in autoNaviUrls(url)) {
        if (await swSys.invokeMethod<bool>('naviOeffnen', {'url': u}) ?? false) return true;
      }
      return false;
    } catch (e) {
      debugPrint('CarPlay: $e');
      return false;
    }
  }

  /// Die Vorlage für Spracheingabe gibt es für diese Art App erst ab iOS 27
  static bool get _stimmeMoeglich {
    final v = int.tryParse(RegExp(r'(\d+)').firstMatch(Platform.operatingSystemVersion)?.group(1) ?? '') ?? 0;
    return v >= 27;
  }

  Future<String?> _sprechen(String modus) async {
    final t = CPVoiceControlTemplate(voiceControlStates: [
      CPVoiceControlState(identifier: 'hoert', titleVariants: [tr('Sprich jetzt …')]),
    ], onDismiss: () => SprachEingabe.i.abbrechen());
    if (!await FlutterCarplay.showVoiceControl(template: t)) return null;
    try {
      return await SprachEingabe.i.hoeren(modus);
    } finally {
      await FlutterCarplay.popModal();
    }
  }
}
