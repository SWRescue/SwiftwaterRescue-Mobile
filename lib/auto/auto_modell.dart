// Seite auf dem Fahrzeugdisplay als Daten, ohne Bezug zu CarPlay: So lässt sie sich ohne Auto testen.

typedef AutoTun = Future<void> Function();

/// Zeile einer Liste; ohne [tun] nur zum Lesen
class AutoZeile {
  const AutoZeile(this.id, this.text, {this.detail = '', this.tun});
  final String id, text, detail;
  final AutoTun? tun;
}

enum AutoArt { normal, bestaetigen, abbrechen }

class AutoKnopf {
  const AutoKnopf(this.id, this.text, this.tun, {this.art = AutoArt.normal});
  final String id, text;
  final AutoTun tun;
  final AutoArt art;
}

/// Entweder eine Liste ([zeilen]) oder Angaben ([infos]) mit höchstens drei Knöpfen
class AutoSeite {
  const AutoSeite.liste(this.id, this.titel, this.zeilen)
      : infos = const [],
        knoepfe = const [],
        istListe = true;
  const AutoSeite.info(this.id, this.titel, this.infos, [this.knoepfe = const []])
      : zeilen = const [],
        istListe = false;

  final String id, titel;
  final bool istListe;
  final List<AutoZeile> zeilen;
  final List<(String, String)> infos;
  final List<AutoKnopf> knoepfe;

  /// Alles Sichtbare: Nur bei einer Änderung zeichnet CarPlay neu
  String get stand => istListe
      ? [titel, for (final z in zeilen) '${z.id}|${z.text}|${z.detail}|${z.tun != null}'].join('\n')
      : [titel, for (final (a, b) in infos) '$a|$b', for (final k in knoepfe) '${k.id}|${k.text}'].join('\n');
}
