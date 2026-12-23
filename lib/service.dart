// Android: Vordergrunddienst, der alle aktiven Konten im eingestellten Abstand abfragt (monitor.dart), auch bei geschlossener App
// und nach einem Neustart. Android verlangt dafür eine dauerhafte Meldung («Bereit für Alarme»). Seit Issue #179 läuft er nur noch,
// wenn er nötig ist (serviceNeeded): ein aktives Konto ohne Push (dann kämen Alarme bei geschlossener App sonst nicht an), die Teilnahme
// an einem Einsatz (Standort im Hintergrund teilen, track.dart) oder die Einstellung «Immer im Hintergrund abfragen» (svc_always).
// Sonst kommen Alarme, Nachrichten und Einsatzende über Push (push.dart). iOS erlaubt keinen solchen Dienst: dort fragt die App nur,
// solange sie offen ist, und im Hintergrund kommt der Alarm über Push.
import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:record/record.dart';

import 'accounts.dart';
import 'fahrtwache.dart';
import 'monitor.dart';
import 'notify.dart';
import 'push.dart';
import 'sys.dart';
import 'track.dart';
import 'i18n.dart';

final service = FlutterBackgroundService();

/// Mit «Immer zulassen» läuft der Dienst zusätzlich als Typ location: Ab Android 14 erhält er nur so Positionen bei gesperrtem
/// Bildschirm. Ohne diese Berechtigung darf er den Typ nicht tragen (sonst bricht der Start, z. B. nach einem Neustart, ab).
bool? _cfgLoc;

/// Funk (Issue #113): Während einer Live-Konferenz (vx_conf, gesetzt in inc/voice.dart) trägt der Dienst zusätzlich den Typ microphone.
/// Android lässt das Mikrofon bei gesperrtem Bildschirm nur so weiterlaufen; gestartet wird er beim Beitritt, also mit offener App.
bool? _cfgMic;
Future<bool> _micWanted() async => (await prefs.getBool('vx_conf') ?? false) && await micGranted();
Future<bool> micGranted() async {
  final r = AudioRecorder();
  try {
    return await r.hasPermission(request: false);
  } catch (_) {
    return false;
  } finally {
    await r.dispose();
  }
}

Future<void> configureService() async {
  if (!Platform.isAndroid) return;
  await initNotes();
  final loc = await locLevel() == locAlways, mic = await _micWanted();
  _cfgLoc = loc;
  _cfgMic = mic;
  await service.configure(
      androidConfiguration: AndroidConfiguration(
          onStart: serviceMain,
          autoStart: false,
          autoStartOnBoot: true,
          isForegroundMode: true,
          notificationChannelId: chService,
          initialNotificationTitle: 'Swiftwater Rescue',
          initialNotificationContent: 'Bereit für Alarme',
          foregroundServiceNotificationId: serviceNoteId,
          foregroundServiceTypes: [AndroidForegroundType.specialUse, if (loc) AndroidForegroundType.location, if (mic) AndroidForegroundType.microphone]),
      iosConfiguration: IosConfiguration(autoStart: false));
}

/// Einstellung «Immer im Hintergrund abfragen», auch wenn Push eingerichtet ist (z. B. Geräte, die Push-Nachrichten zurückhalten).
Future<bool> serviceAlways() async => (await prefs.getBool('svc_always')) ?? false;

/// Braucht es den Dienst? Mindestens ein aktives Konto und eines davon ohne Push oder im Einsatz, oder die Einstellung svc_always (Issue #179).
Future<bool> serviceNeeded() async {
  final l = (await Accounts.load()).where((a) => a.active && !a.loggedOut).toList();
  if (l.isEmpty) return false;
  if (await serviceAlways()) return true;
  if (await _micWanted()) return true; // Live-Konferenz im Hintergrund (Issue #113)
  if (await Fahrtwache.aktiv()) return true; // misst gerade eine Fahrt ausserhalb eines Einsatzes
  for (final a in l) {
    if (await pushStatus(a) != 'on') return true; // ohne Push nur über die Abfrage
    if ((await accState(a.id)).joined) return true; // Standort im Einsatz teilen, Einsatzende erkennen
  }
  return false;
}

/// Dienst starten, wenn er nötig ist (serviceNeeded), sonst beenden.
Future<void> syncService() async {
  if (!Platform.isAndroid) return;
  final on = await serviceNeeded();
  var run = await service.isRunning();
  if (_cfgLoc != (await locLevel() == locAlways) || _cfgMic != await _micWanted()) {
    // Standortberechtigung geändert: neu einrichten und, falls er läuft, den Dienst mit den neuen Typen neu starten
    await configureService();
    if (run) {
      service.invoke('stop');
      for (var i = 0; i < 30 && await service.isRunning(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      run = await service.isRunning();
    }
  }
  if (on && !run) {
    await service.startService();
  } else if (!on && run) {
    service.invoke('stop');
  } else if (on) {
    service.invoke('poll'); // sofort neu abfragen (z. B. nach dem Anmelden)
  }
}

@pragma('vm:entry-point')
Future<void> serviceMain(ServiceInstance s) async {
  DartPluginRegistrant.ensureInitialized();
  WidgetsFlutterBinding.ensureInitialized();
  await I18n.load(); // Mehrsprachigkeit (Issue #66): Meldungen in der gewählten Sprache
  await initNotes();
  var busy = false, stop = false;
  Timer? t;
  Future<void> run() async {
    if (busy || stop) return;
    busy = true;
    try {
      await I18n.load(); // Wahl in der App übernehmen
      await refreshChannels(); // «Nicht stören» umgehen, sobald der Zugriff erteilt ist
      final n = await pollAll();
      if (n == 0 || !await serviceNeeded()) {
        // nicht mehr nötig (z. B. Einsatz beendet, Push eingerichtet): beenden, die dauerhafte Meldung verschwindet (Issue #179)
        Tracker.stop();
        stop = true;
        await s.stopSelf();
        return;
      }
      final hm = DateTime.now();
      final txt = '$n ${n == 1 ? 'Konto' : 'Konten'} · zuletzt ${hm.hour.toString().padLeft(2, '0')}:${hm.minute.toString().padLeft(2, '0')}${Tracker.active ? ' · Standort wird geteilt' : ''}';
      if (s is AndroidServiceInstance) {
        await notes.show(
            id: serviceNoteId,
            title: tr('Bereit für Alarme'),
            body: tr(txt),
            notificationDetails: const NotificationDetails(
                android: AndroidNotificationDetails(chService, 'Bereitschaft', icon: 'ic_stat_sw', ongoing: true, importance: Importance.min, priority: Priority.min, showWhen: false, silent: true)));
      }
      s.invoke('update', {'at': DateTime.now().millisecondsSinceEpoch});
    } finally {
      busy = false;
    }
  }

  var gen = 0; // Generation der Planung: eine ersetzte plant sich nicht neu
  Future<void> schedule() async {
    t?.cancel();
    final g = ++gen;
    if (stop) return;
    // adaptiv (monitor.dart naechsteAbfrage): nach jeder Abfrage neu bestimmt
    final sek = await naechsteAbfrage();
    if (g != gen || stop) return;
    t = Timer(Duration(seconds: sek), () async {
      await run();
      if (g == gen) await schedule();
    });
  }

  s.on('stop').listen((_) async {
    stop = true;
    Tracker.stop();
    t?.cancel();
    await s.stopSelf();
  });
  s.on('poll').listen((_) => run());
  s.on('interval').listen((_) => schedule());
  await schedule();
  await run();
}
