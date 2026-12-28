// Vorlesen und Spracheingabe der Ansicht «Anfahrt». Vorgelesen wird nur mit Stimmen auf dem Gerät, damit kein Inhalt des
// Einsatzes an einen Dienst geht. Die Spracheingabe liefert nur Text, die Aufnahme wird nicht gespeichert; ob sie die Dienste von
// Apple und Google brauchen darf, bestimmt die Organisation (geraet | dienste | aus).
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'i18n.dart';
import 'sys.dart';

/// Reihenfolge der Sprachvarianten: beim Vorlesen und bei den Diensten zuerst die Schweiz, auf dem Gerät zuerst die grossen
/// Varianten (für de-CH gibt es dort meist kein Sprachmodell)
List<String> sprachvarianten(String lang, {bool geraet = false}) => switch (lang) {
      'fr' => geraet ? ['fr-FR', 'fr-CH'] : ['fr-CH', 'fr-FR'],
      'it' => geraet ? ['it-IT', 'it-CH'] : ['it-CH', 'it-IT'],
      'en' => ['en-GB', 'en-US'],
      _ => geraet ? ['de-DE', 'de-CH', 'de-AT'] : ['de-CH', 'de-DE', 'de-AT'],
    };

String _kenn(Object? l) => '${l ?? ''}'.replaceAll('_', '-').toLowerCase();

/// Passende Kennung aus den vorhandenen: gewünschte Variante, sonst irgendeine der Sprache, sonst null
String? varianteWaehlen(Iterable<String> da, String lang, {bool geraet = false}) {
  for (final v in sprachvarianten(lang, geraet: geraet)) {
    final t = da.where((x) => _kenn(x) == v.toLowerCase()).firstOrNull;
    if (t != null) return t;
  }
  return da.where((x) => _kenn(x).split('-').first == lang).firstOrNull;
}

/// Stimme auf dem Gerät: nie eine, die das Netz braucht oder erst geladen werden müsste
Map<String, String>? stimmeWaehlen(Iterable<Object?> stimmen, String lang) {
  final l = [
    for (final v in stimmen)
      if (v is Map && v['name'] != null && '${v['network_required'] ?? '0'}' == '0' && !'${v['features'] ?? ''}'.contains('notInstalled')) v,
  ];
  final ort = varianteWaehlen(l.map((v) => '${v['locale']}'), lang);
  final v = ort == null ? null : l.where((v) => '${v['locale']}' == ort).firstOrNull;
  return v == null ? null : {'name': '${v['name']}', 'locale': '${v['locale']}'};
}

/// Liest Texte der Reihe nach vor; im Test ersetzbar
class Vorleser {
  static Vorleser i = Vorleser();

  FlutterTts? _tts;
  String _sprache = '';
  bool _da = false;
  int _gen = 0;
  Future<void> _reihe = Future.value();

  /// Ändert sich mit jedem [stopp]: Was vorher wartete, gilt dann nicht mehr
  int get stand => _gen;

  /// Gibt es eine Stimme auf dem Gerät in der Sprache der App?
  Future<bool> bereit() async {
    if (!Platform.isAndroid && !Platform.isIOS) return false;
    if (_tts != null && _sprache == I18n.lang) return _da;
    try {
      final t = _tts ??= FlutterTts();
      await t.awaitSpeakCompletion(true);
      if (Platform.isIOS) {
        // Navi und Musik werden leiser statt zu verstummen
        await t.setSharedInstance(true);
        await t.setIosAudioCategory(IosTextToSpeechAudioCategory.playback,
            [IosTextToSpeechAudioCategoryOptions.duckOthers, IosTextToSpeechAudioCategoryOptions.interruptSpokenAudioAndMixWithOthers], IosTextToSpeechAudioMode.voicePrompt);
      } else {
        await t.setAudioAttributesForNavigation();
      }
      final v = await t.getVoices, s = v is List ? stimmeWaehlen(v, I18n.lang) : null;
      _sprache = I18n.lang;
      _da = s != null;
      if (s != null) await t.setVoice(s);
    } catch (e) {
      debugPrint('Vorlesen: $e');
      _da = false;
    }
    return _da;
  }

  /// Vorlesen, nach den schon wartenden Texten. true, wenn der Text ganz vorgelesen wurde.
  Future<bool> lies(String text) {
    final g = _gen, c = Completer<bool>();
    _reihe = _reihe.then((_) async {
      var ok = false;
      try {
        if (g == _gen && text.trim().isNotEmpty && await bereit()) {
          await _tts!.speak(text, focus: true).timeout(Duration(seconds: 10 + text.length ~/ 6));
          ok = g == _gen;
        }
      } catch (e) {
        debugPrint('Vorlesen: $e');
      }
      c.complete(ok);
    });
    return c.future;
  }

  /// Sofort still, auch die wartenden Texte
  Future<void> stopp() async {
    _gen++;
    try {
      await _tts?.stop();
    } catch (_) {}
  }
}

/// Spracheingabe: einmal sprechen, Text zurück; im Test ersetzbar
class SprachEingabe {
  static SprachEingabe i = SprachEingabe();

  final _stt = SpeechToText();
  Completer<String?>? _c;
  String _text = '';
  bool _gesperrt = false; // auf diesem Gerät nicht möglich (Erkennung fehlt, Berechtigung verweigert)

  /// Knopf anbieten? modus: geraet | dienste | aus
  Future<bool> moeglich(String modus) async {
    if (modus == 'aus' || _gesperrt) return false;
    if (Platform.isIOS) return true; // ob die Sprache auf dem Gerät erkannt wird, zeigt erst der Versuch
    final n = await spracherkennung();
    return modus == 'dienste' ? n > 0 : n == 2;
  }

  Future<bool> _start() async {
    try {
      return await _stt.initialize(
          onError: (e) {
            if (e.errorMsg.contains('onDevice') || e.errorMsg.contains('language') || e.errorMsg.contains('permission')) _gesperrt = true;
            _fertig();
          },
          onStatus: (s) {
            if (s == SpeechToText.doneStatus) _fertig();
          });
    } catch (e) {
      debugPrint('Spracheingabe: $e');
      return false;
    }
  }

  void _fertig() {
    final c = _c;
    if (c != null && !c.isCompleted) c.complete(_text.trim().isEmpty ? null : _text.trim());
  }

  /// Zuhören, bis die Person aufhört zu sprechen; null = nichts verstanden, abgebrochen oder nicht möglich
  Future<String?> hoeren(String modus, {ValueChanged<String>? teil}) async {
    if (!await moeglich(modus) || !await _start()) {
      _gesperrt = true;
      return null;
    }
    final geraet = modus != 'dienste';
    _text = '';
    final c = _c = Completer<String?>();
    try {
      final da = (await _stt.locales()).map((l) => l.localeId);
      await _stt.listen(
          onResult: (r) {
            _text = r.recognizedWords;
            teil?.call(_text);
            if (r.finalResult) _fertig();
          },
          listenOptions: SpeechListenOptions(
              onDevice: geraet, // nie stillschweigend über einen Dienst
              cancelOnError: true,
              listenMode: ListenMode.dictation,
              listenFor: const Duration(seconds: 30),
              pauseFor: const Duration(seconds: 3),
              localeId: varianteWaehlen(da, I18n.lang, geraet: geraet)));
    } catch (e) {
      debugPrint('Spracheingabe: $e');
      _fertig();
    }
    final r = await c.future.timeout(const Duration(seconds: 40), onTimeout: () => null);
    _c = null;
    return r;
  }

  /// Fertig gesprochen: mit dem bisher Verstandenen weiter
  Future<void> beenden() async {
    try {
      await _stt.stop();
    } catch (_) {}
    Timer(const Duration(seconds: 1), _fertig);
  }

  Future<void> abbrechen() async {
    _text = '';
    try {
      await _stt.cancel();
    } catch (_) {}
    _fertig();
  }
}
