// NFC ohne Gerät: Tags, die sich wie echte verhalten, und ein Leser, der sie der App hinhält
import 'package:nfc_manager/ndef_record.dart';
import 'package:swiftwater_rescue/nfc.dart';

class TestTag implements NfcGriff {
  TestTag({this.inhalt, this.ndef = true, this.formatierbar = false, this.beschreibbar = true, this.platz = 492, this.sperrbar = true, this.sperreWirkt = true, this.verfaelscht = false, this.wirft = false});
  @override
  NdefMessage? inhalt;
  @override
  bool ndef, formatierbar, beschreibbar;
  @override
  int? platz;
  @override
  bool? sperrbar;
  bool sperreWirkt, verfaelscht, wirft;
  int geschrieben = 0, gesperrt = 0;

  @override
  Future<void> schreiben(NdefMessage m) async {
    if (wirft) throw StateError('Tag weg');
    geschrieben++;
    if (!verfaelscht) inhalt = m;
  }

  /// Beim nächsten Antippen ist ein formatierter Tag ein gewöhnlicher
  void neuAuflegen() {
    if (!formatierbar || inhalt == null) return;
    ndef = true;
    formatierbar = false;
  }

  @override
  Future<NdefMessage?> lesen() async => inhalt;
  @override
  Future<void> sperren() async {
    gesperrt++;
    if (sperreWirkt) beschreibbar = false;
  }
}

class TestNfc implements Nfc {
  TestNfc({this.jetzt = NfcStand.an, this.fenster = false});
  NfcStand jetzt;
  @override
  final bool fenster;
  Future<void> Function(NfcGriff t)? _erkannt;
  void Function()? _beendet;
  int starts = 0;
  bool get liest => _erkannt != null;

  @override
  Future<NfcStand> stand() async => jetzt;
  @override
  Future<void> starten(String hinweis, Future<void> Function(NfcGriff t) erkannt, void Function() beendet) async {
    starts++;
    _erkannt = erkannt;
    _beendet = beendet;
  }

  @override
  Future<void> stoppen() async => _erkannt = null;

  Future<void> antippen(NfcGriff t) async => _erkannt?.call(t);

  /// iOS beendet das Lesefenster von selbst
  void ablaufen() {
    _erkannt = null;
    _beendet?.call();
  }
}
