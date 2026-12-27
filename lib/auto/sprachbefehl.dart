// Gesprochene Antworten aus Android Auto verstehen. Nur der ganze Satz zählt als Befehl: «Übernehmen kann ich erst um drei» löst nichts
// aus und geht als Nachricht hinaus. Im Zweifel ist es nie ein Befehl.

enum Befehl { uebernehmen, kannNicht, erledigt, verspaetet, verstanden, text }

/// Eigener Auftrag, wie ihn Unterhaltung und App kennen
class BefehlAuftrag {
  const BefehlAuftrag(this.id, this.kuerzel, {this.offen = true});
  final String id, kuerzel;

  /// offen = noch zu übernehmen, sonst von mir übernommen
  final bool offen;
}

typedef Verstanden = ({Befehl befehl, String? auftrag, int? minuten});

const _worte = {
  'de': {
    Befehl.uebernehmen: ['übernehmen', 'auftrag übernehmen', 'auftrag übernommen', 'übernommen', 'übernehme ich', 'ich übernehme', 'ja übernehmen', 'ja übernehme ich', 'ja ich übernehme'],
    Befehl.kannNicht: ['kann nicht', 'ich kann nicht', 'nein kann nicht', 'nein ich kann nicht', 'kann ich nicht', 'nein kann ich nicht', 'geht nicht'],
    Befehl.erledigt: ['erledigt', 'auftrag erledigt', 'ist erledigt', 'habe ich erledigt'],
    Befehl.verstanden: ['verstanden', 'ok', 'okay', 'okey', 'alles klar', 'ist gut', 'gelesen'],
  },
  'en': {
    Befehl.uebernehmen: ['accept', 'accept task', 'i accept', 'accepted', 'i will take it', "i'll take it", 'yes i will take it', "yes i'll take it", 'take it'],
    Befehl.kannNicht: ["can't", 'cannot', "i can't", 'i cannot', "no i can't", 'no i cannot', "can't do it", 'unable'],
    Befehl.erledigt: ['done', 'task done', "it's done", 'completed'],
    Befehl.verstanden: ['understood', 'ok', 'okay', 'roger', 'copy', 'got it', 'all right'],
  },
  'fr': {
    Befehl.uebernehmen: ['accepter', "j'accepte", "oui j'accepte", 'je prends', 'je la prends', 'oui je prends', 'je prends la mission', 'accepté'],
    Befehl.kannNicht: ['je ne peux pas', 'je peux pas', 'non je ne peux pas', 'non je peux pas', 'pas possible', 'impossible'],
    Befehl.erledigt: ['terminé', 'mission terminée', "c'est terminé", "c'est fait", 'fait'],
    Befehl.verstanden: ['compris', 'ok', 'okay', "d'accord", 'bien compris', 'bien reçu', 'reçu'],
  },
  'it': {
    Befehl.uebernehmen: ['accetto', 'sì accetto', 'accettare', 'accetta', 'lo prendo io', 'prendo io', 'ci penso io', 'sì ci penso io'],
    Befehl.kannNicht: ['non posso', 'no non posso', 'non riesco', 'no non riesco', 'non è possibile', 'impossibile'],
    Befehl.erledigt: ['fatto', 'incarico terminato', 'terminato', 'completato'],
    Befehl.verstanden: ['capito', 'ho capito', 'ok', 'okay', 'va bene', 'ricevuto', "d'accordo"],
  },
};

/// Kurze Antwort: zählt nur direkt auf einen Auftrag, sonst wäre unklar, worauf sie sich bezieht
const _jaNein = {
  'de': (['ja'], ['nein']),
  'en': (['yes'], ['no']),
  'fr': (['oui'], ['non']),
  'it': (['sì', 'si'], ['no']),
};

const _spaet = {
  'de': [r'(?:ich )?(?:bin |habe )?(?:verspätet|verspätung|verspäte mich)(?: um)? (\S+) (?:min|minuten?)', r'(?:ich komme )?(\S+) (?:min|minuten?) (?:verspätet|verspätung|später|zu spät)'],
  'en': [r"(?:i am |i'm )?(?:delayed|delay|late)(?: by)? (\S+) (?:min|minutes?)", r"(?:i am |i'm )?(\S+) (?:min|minutes?) (?:late|later|delay)"],
  'fr': [r"(?:j'ai (?:un )?)?(?:retard|en retard)(?: de)? (\S+) (?:min|minutes?)", r"(?:j'ai )?(\S+) (?:min|minutes?) de retard"],
  'it': [r'(?:sono )?(?:ritardo|in ritardo)(?: di)? (\S+) (?:min|minuti|minuto)', r'(?:ho )?(\S+) (?:min|minuti|minuto) di ritardo'],
};

const _zahl = {
  'de': {'fünf': 5, 'zehn': 10, 'fünfzehn': 15, 'zwanzig': 20, 'dreissig': 30, 'dreißig': 30, 'fünfundvierzig': 45, 'sechzig': 60},
  'en': {'five': 5, 'ten': 10, 'fifteen': 15, 'twenty': 20, 'thirty': 30, 'sixty': 60},
  'fr': {'cinq': 5, 'dix': 10, 'quinze': 15, 'vingt': 20, 'trente': 30, 'soixante': 60},
  'it': {'cinque': 5, 'dieci': 10, 'quindici': 15, 'venti': 20, 'trenta': 30, 'sessanta': 60},
};

String _glatt(String t) => t.toLowerCase().replaceAll('’', "'").replaceAll(RegExp(r'[.,;:!?«»"„“”]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

/// Kürzel zu Beginn oder am Ende («A2 übernehmen», «übernehmen a 2»); Rückgabe: Rest und genannter Auftrag
(String, BefehlAuftrag?) _kuerzelWeg(String t, List<BefehlAuftrag> l) {
  for (final a in l.where((a) => a.kuerzel.isNotEmpty)) {
    final k = a.kuerzel.toLowerCase().split('').where((c) => c.trim().isNotEmpty).map(RegExp.escape).join(' ?');
    const wort = r'(?:auftrag |task |mission |incarico )?';
    for (final r in [RegExp('^$wort$k (.+)\$'), RegExp('^(.+?) $wort$k\$')]) {
      if (r.firstMatch(t) case final m?) return (m[1]!, a);
    }
  }
  return (t, null);
}

/// [letzterIstAuftrag]: Das Letzte in der Unterhaltung war ein Auftrag, dann genügt auch «Ja» oder «Nein»
Verstanden befehlAus(String gesprochen, String sprache, List<BefehlAuftrag> auftraege, {bool letzterIstAuftrag = false}) {
  const Verstanden text = (befehl: Befehl.text, auftrag: null, minuten: null);
  final lang = _worte.containsKey(sprache) ? sprache : 'de';
  final (satz, genannt) = _kuerzelWeg(_glatt(gesprochen), auftraege);
  if (satz.isEmpty) return text;
  if (genannt == null) {
    for (final r in _spaet[lang]!) {
      final m = RegExp('^$r\$').firstMatch(satz);
      if (m == null) continue;
      final n = int.tryParse(m[1]!) ?? _zahl[lang]![m[1]!];
      return n == null || n < 1 || n > 120 ? text : (befehl: Befehl.verspaetet, auftrag: null, minuten: n);
    }
  }
  var b = _worte[lang]!.entries.where((e) => e.value.contains(satz)).firstOrNull?.key;
  if (b == null && (letzterIstAuftrag || genannt != null)) {
    final (ja, nein) = _jaNein[lang]!;
    b = ja.contains(satz) ? Befehl.uebernehmen : (nein.contains(satz) ? Befehl.kannNicht : null);
  }
  if (b == null) return text;
  if (b == Befehl.verstanden) return genannt == null ? (befehl: b, auftrag: null, minuten: null) : text;
  // Übernehmen und Ablehnen gelten einem offenen, «Erledigt» einem übernommenen Auftrag, und nur, wenn klar ist, welchem
  final l = (genannt == null ? auftraege : [genannt]).where((a) => a.offen == (b != Befehl.erledigt)).toList();
  return l.length == 1 ? (befehl: b, auftrag: l.first.id, minuten: null) : text;
}
