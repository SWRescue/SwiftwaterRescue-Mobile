// Zustellung für die Einsatzleitung: «zugestellt» beim Empfang, «gesehen», sobald ein Auftrag oder eine Nachricht angezeigt oder
// vorgelesen wurde. Gemeldet wird aus der offenen App (inc/store_anfahrt.dart), der Überwachung (monitor.dart) und aus Push (push.dart).
// Der Server übernimmt nur, was an die Person geht und von der Einsatzleitung kommt; je Eintrag gilt das erste Mal.
import 'api.dart';
import 'ausgang.dart' show voruebergehend;

const zuAuftrag = 'auftrag', zuNachricht = 'nachricht';

/// Zeitpunkt für den Server: Gerätezeit plus Abweichung (Server minus Gerät in s)
String serverzeit(DateTime t, [double skew = 0]) => t.add(Duration(milliseconds: (skew * 1000).round())).toUtc().toIso8601String();

/// Ein Eintrag: Art, Kennung (Zahl der App oder GUID) und die Zeitpunkte
class ZuEintrag {
  ZuEintrag(this.art, this.id, {this.zugestellt, this.gesehen});
  final String art;
  final Object id;
  String? zugestellt, gesehen;
  Map<String, dynamic> toJson() => {'art': art, 'id': id, 'd': ?zugestellt, 's': ?gesehen};
}

/// Melden; einsatz = Kennung (GUID), sonst gilt der angezeigte. false = später nochmals versuchen (kein Netz).
/// Ein Server ohne diese Funktion antwortet mit einem Fehler, dann bleibt es dabei.
Future<bool> zustellungMelden(Api api, List<ZuEintrag> l, {String? einsatz}) async {
  if (l.isEmpty || !api.neu) return true;
  try {
    await api.call('incident/zustellungen', body: {'items': [for (final e in l) e.toJson()], 'inc': ?einsatz});
    return true;
  } catch (e) {
    return !voruebergehend(e);
  }
}
