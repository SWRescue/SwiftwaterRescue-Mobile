// Erreichbarkeit (Issue #308, Gegenstück zu web/api/reach.php und reachReport in web/einsatz/offline.js): Die App meldet jedem aktiven Konto
// den Zustand dieses Geräts (reach/report) beim Start und bei der Rückkehr (nach syncPush), höchstens alle 30 min, sofort bei Änderungen.
// Stiller Test: Der Server sendet regelmässig einen Daten-Push mit ping (nichts anzeigen); die App quittiert ihn mit ack = ping, auch geschlossen im Hintergrund
// (Android: FCM-Datennachricht hoher Priorität weckt die App; iOS: Hintergrund-Push, das System stellt ihn nicht immer zu, nach Beenden durch den Benutzer gar nicht).
import 'dart:convert';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'accounts.dart';
import 'monitor.dart';
import 'notify.dart';
import 'push.dart';
import 'service.dart';
import 'sys.dart';

const _repMs = 30 * 60 * 1000;

/// Zeitpunkt (s) des zuletzt empfangenen Pushs merken (Anzeige in der Verwaltung)
Future<void> reachPushSeen() => prefs.setInt('reach_push', DateTime.now().millisecondsSinceEpoch ~/ 1000);

/// Zustand dieses Geräts: notif, crit, loc, bat (Android), svc (Android)
Future<Map<String, dynamic>> _state() async {
  final st = <String, dynamic>{};
  try {
    if (Platform.isAndroid) {
      final an = notes.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      final en = await an?.areNotificationsEnabled();
      if (en != null) st['notif'] = en ? 1 : 0;
      final dnd = await hasDndAccess();
      if (dnd != null) st['crit'] = dnd ? 1 : 0;
      final bat = await batteryExempt();
      if (bat != null) st['bat'] = bat ? 1 : 0;
      st['svc'] = await serviceAlways() ? 1 : 0;
    } else if (Firebase.apps.isNotEmpty) {
      final s = await FirebaseMessaging.instance.getNotificationSettings();
      st['notif'] = s.authorizationStatus == AuthorizationStatus.authorized || s.authorizationStatus == AuthorizationStatus.provisional ? 1 : 0;
      st['crit'] = s.criticalAlert == AppleNotificationSetting.enabled ? 1 : 0;
    }
  } catch (e) {
    debugPrint('Erreichbarkeit: $e');
  }
  st['loc'] = await locLevel();
  return st;
}

/// Zustand an ein Konto melden; ack = stiller Test, den das Gerät gerade erhalten hat (immer senden)
/// Mit ack nur die Quittung senden, ohne Zustand: Im Hintergrund (App geschlossen) stehen die eigenen Kanäle (sys.dart) nicht zur Verfügung,
/// der Test soll nur zeigen, dass ein Push das Gerät erreicht und die App aufweckt.
Future<void> reachReport(Account a, {int? ack, Map<String, dynamic>? st}) async {
  if (!a.active || a.loggedOut) return;
  final pa = await prefs.getInt('reach_push');
  if (ack != null) {
    try {
      await a.api.call('reach/report', body: <String, dynamic>{'kind': Platform.isIOS ? 'ios' : 'android', 'ack': ack, 'push_at': ?pa});
    } catch (e) {
      debugPrint('Erreichbarkeit ${a.label}: $e');
    }
    return;
  }
  st ??= await _state();
  final pu = await prefs.getString('push_${a.id}');
  final body = <String, dynamic>{'kind': Platform.isIOS ? 'ios' : 'android', 'st': st, 'push_at': ?pa, 'push_on': pu != null && pu != 'none' ? 1 : 0};
  final k = 'reach_${a.id}', sig = jsonEncode(st), now = DateTime.now().millisecondsSinceEpoch;
  final last = await prefs.getString(k);
  if (last != null) {
    final m = jsonDecode(last);
    if (m is Map && m['s'] == sig && now - (m['t'] as int? ?? 0) < _repMs) return;
  }
  try {
    await a.api.call('reach/report', body: body);
    await prefs.setString(k, jsonEncode({'s': sig, 't': now}));
  } catch (e) {
    debugPrint('Erreichbarkeit ${a.label}: $e'); // ältere Server kennen die Route nicht
  }
}

/// Alle aktiven Konten (nach syncPush)
Future<void> reachAll() async {
  final st = await _state();
  for (final a in await Accounts.load()) {
    await reachReport(a, st: st);
  }
}

/// Stiller Test (Daten ping): quittieren, nichts anzeigen. true = war ein stiller Test.
Future<bool> reachPing(Map<String, dynamic> d) async {
  final p = int.tryParse('${d['ping'] ?? ''}');
  if (p == null) return false;
  await reachPushSeen();
  final a = await accountFor(d);
  if (a != null) await reachReport(a, ack: p);
  return true;
}
