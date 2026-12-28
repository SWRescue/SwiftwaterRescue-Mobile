// Rangfolge beim Vorlesen: Eine Gefahr unterbricht, alles andere wartet. Unterbrochenes kommt danach nochmals von vorn.
import 'dart:async';

import '../sprache.dart';

/// Je höher, desto dringender; 0 = Auftrag, Nachricht und Hinweise
const vorRueckzug = 5, vorNotruf = 4, vorTotmann = 3, vorUnwetter = 2;

/// Rang zum Schlüssel einer Meldung (Rückzugsalarm und Räumung, Notruf, Rückfrage «Alles in Ordnung?» und Postenkontrolle, Pegel)
int vorRang(String key) {
  final art = key.split(':').first;
  return switch (art) {
    'rueckzug' || 'raeumung' => vorRueckzug,
    'x' => vorNotruf,
    'd' || 'pk' => vorTotmann,
    'h' || 'hy' || 'mt' => vorUnwetter,
    _ => 0,
  };
}

class _Text {
  _Text(this.text, this.rang, this.stand);
  final String text;
  final int rang;
  int stand;
  final fertig = Completer<bool>();
}

final _warten = <_Text>[];
_Text? _jetzt;

/// Vorlesen nach Rang; true, wenn der Text ganz vorgelesen wurde. Ein [Vorleser.stopp] verwirft auch die wartenden Texte.
Future<bool> vorlesenNachRang(String text, [int rang = 0]) {
  final t = _Text(text, rang, Vorleser.i.stand), laeuft = _jetzt;
  _einreihen(t);
  if (laeuft == null) {
    unawaited(_lesen());
  } else if (rang > laeuft.rang) {
    unawaited(Vorleser.i.stopp());
    laeuft.stand = -1; // unterbrochen, nicht abgebrochen
    for (final w in _warten) {
      w.stand = Vorleser.i.stand;
    }
  }
  return t.fertig.future;
}

void _einreihen(_Text t, {bool vorne = false}) {
  final n = _warten.indexWhere((w) => vorne ? w.rang <= t.rang : w.rang < t.rang);
  _warten.insert(n < 0 ? _warten.length : n, t);
}

Future<void> _lesen() async {
  while (_warten.isNotEmpty) {
    final t = _warten.removeAt(0);
    if (t.stand != Vorleser.i.stand) {
      t.fertig.complete(false);
      continue;
    }
    _jetzt = t;
    var ok = false;
    try {
      ok = await Vorleser.i.lies(t.text);
    } catch (_) {}
    _jetzt = null;
    if (t.stand == -1 && !ok) {
      t.stand = Vorleser.i.stand;
      _einreihen(t, vorne: true);
      continue;
    }
    t.fertig.complete(ok);
  }
}
