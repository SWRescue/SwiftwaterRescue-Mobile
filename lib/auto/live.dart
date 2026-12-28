// Live-Aktivität (iOS): der laufende Einsatz auf dem Sperrbildschirm und im Dashboard von CarPlay. Solange die App läuft, führt sie die
// Anzeige selbst nach, sonst der Server über Push. Dafür erhält er das Token der Aktivität. Personen kommen nicht vor.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:sw_sys/sw_sys.dart';

import '../i18n.dart';
import '../inc/status.dart' show stDef, stOf;
import '../inc/store.dart';
import '../inc/util.dart';
import '../push.dart' show geraetToken;
import 'auto_stand.dart';

class LiveAnzeige {
  static String _zuletzt = '', _gemeldet = '';
  static DateTime _am = DateTime(2000);
  static bool _laeuft = false, _geladen = false;

  /// Stand wie ihn auch der Server schickt (content-state); null ohne eigene Teilnahme
  static J? inhalt(IncStore s) {
    if (!s.joined || !s.autoOn || !AutoEinstellungen.i.nutzen) return null;
    final x = stOf(s, s.uid), name = js(stDef(s, x?['st'])?['name']), ziel = x?['tgt'] is Map ? js(jm(x!['tgt'])['name']) : '', eta = jn(x?['eta']);
    return {
      'code': name.isEmpty ? null : js(x?['st']),
      'status': name.isEmpty ? null : name,
      'ziel': ziel.isEmpty ? null : I18n.ls(ziel),
      'eintreffen': eta == null ? null : eta ~/ 60 * 60,
      'zusagen': jl(s.st?['participants']).where((p) => p['left_at'] == null && p['mode'] != 'declined').length,
    };
  }

  /// Nach jedem Stand vom Server
  static Future<void> pruefen(IncStore s) async {
    if (!Platform.isIOS || s.demo || !s.api.neu || s.me == null || _laeuft) return;
    if (s.otherShown && s.myInc != null) return; // gezeigt wird ein anderer Einsatz, der eigene läuft weiter
    _laeuft = true;
    try {
      if (!_geladen) {
        await AutoEinstellungen.laden();
        _geladen = true;
      }
      final stand = inhalt(s), id = stand == null ? null : '${s.inc!['id']}';
      final neu = jsonEncode([s.acc.id, id, stand]), t = DateTime.now();
      // Unverändert: nur nachfragen, solange der Server das Token noch nicht hat, höchstens jede Minute
      if (neu == _zuletzt && (id == null || _gemeldet.startsWith('$id/') || t.difference(_am) < const Duration(minutes: 1))) return;
      _zuletzt = neu;
      _am = t;
      final r = await swSys.invokeMapMethod<String, Object?>('liveSetzen', {
        'konto': s.acc.id,
        if (stand != null) ...{
          'einsatz': id,
          'titel': js(s.kindOf(s.inc!).name),
          'stand': stand,
          'texte': {'ziel': tr('Ziel'), 'eintreffen': tr('Eintreffen'), 'dabei': tr('dabei')},
        },
      });
      final token = js(r?['token']), beendet = (r?['beendet'] as List? ?? const []).cast<Map>();
      if (beendet.isEmpty && (token.isEmpty || _gemeldet == '$id/$token')) return;
      final geraet = await geraetToken();
      if (geraet == null) return;
      for (final b in beendet) {
        await s.api.call('incident/live', body: {'inc': ji(b['einsatz']), 'an': 0, 'geraet': geraet, 'token': b['token']}).catchError((_) => <String, dynamic>{});
      }
      if (token.isEmpty) return;
      await s.api.call('incident/live', body: {'inc': ji(id), 'an': 1, 'geraet': geraet, 'token': token});
      _gemeldet = '$id/$token';
    } catch (e) {
      debugPrint('Live-Aktivität: $e'); // z. B. Server ohne diese Funktion: Die App führt sie allein nach
    } finally {
      _laeuft = false;
    }
  }

  /// Konto abgemeldet oder entfernt
  static Future<void> ende(String konto) async {
    if (!Platform.isIOS) return;
    _zuletzt = _gemeldet = '';
    try {
      await swSys.invokeMethod('liveSetzen', {'konto': konto});
    } catch (_) {}
  }
}
