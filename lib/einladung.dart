// Einladungslink der Organisation (Issue #179): Die Web-App zeigt im Konto und in der Mitgliederverwaltung unter
// «Mit der App verbinden» einen QR-Code mit dem Link <server>/app/<kennung>. Er enthält nie Zugangsdaten, nur die
// Server-Adresse und die Kennung der Organisation. Die App liest ihn beim Scannen oder aus dem Feld «Server-Adresse»
// und füllt damit die Anmeldung vor.
import 'package:flutter/material.dart' hide Text;
import 'package:mobile_scanner/mobile_scanner.dart';

import 'i18n.dart';

/// Inhalt eines Einladungslinks: Server-Adresse (mit «/» am Ende, wie normBase) und Kennung der Organisation.
class Einladung {
  const Einladung(this.base, this.kennung);
  final String base;
  final String kennung;

  @override
  bool operator ==(Object other) => other is Einladung && other.base == base && other.kennung == kennung;

  @override
  int get hashCode => Object.hash(base, kennung);

  @override
  String toString() => 'Einladung($base, $kennung)';
}

/// Einladungslink lesen; null, wenn der Text keiner ist. Alles vor dem letzten «/app/» ist die Server-Adresse,
/// das Segment danach die Kennung; Abfrage und Anker zählen nicht. Ohne Schema gilt https.
Einladung? einladungAus(String roh) {
  var s = roh.trim();
  if (s.isEmpty || s.contains(RegExp(r'\s'))) return null;
  if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(s)) s = 'https://$s';
  final u = Uri.tryParse(s);
  if (u == null || u.host.isEmpty) return null;
  final teile = List.of(u.pathSegments);
  if (teile.isNotEmpty && teile.last.isEmpty) teile.removeLast();
  if (teile.length < 2 || teile[teile.length - 2] != 'app') return null;
  final kennung = teile.last;
  if (!RegExp(r'^[a-z0-9-]{1,64}$').hasMatch(kennung)) return null;
  final pfad = '/${teile.sublist(0, teile.length - 2).map((t) => '$t/').join()}';
  final base = u.replace(path: pfad, query: '', fragment: '').toString().replaceAll(RegExp(r'[?#]+$'), '');
  return Einladung(base, kennung);
}

/// Vollbild mit Kamera: liefert die erste gültige Einladung (oder null beim Zurückgehen).
class EinladungScannen extends StatefulWidget {
  const EinladungScannen({super.key});
  @override
  State<EinladungScannen> createState() => _EinladungScannenState();
}

class _EinladungScannenState extends State<EinladungScannen> {
  final _kamera = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  bool _fertig = false, _fremd = false;

  @override
  void dispose() {
    _kamera.dispose();
    super.dispose();
  }

  void _erkannt(BarcodeCapture c) {
    if (_fertig) return;
    for (final b in c.barcodes) {
      final e = einladungAus(b.rawValue ?? '');
      if (e != null) {
        _fertig = true;
        Navigator.pop(context, e);
        return;
      }
    }
    // Ein anderer QR-Code (z. B. der eines Einsatzes): Hinweis statt stiller Untätigkeit
    if (!_fremd && c.barcodes.isNotEmpty) setState(() => _fremd = true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Einladung scannen')),
      body: Stack(children: [
        MobileScanner(
          controller: _kamera,
          onDetect: _erkannt,
          errorBuilder: (_, f) => Center(
              child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(f.errorCode == MobileScannerErrorCode.permissionDenied ? 'Ohne Zugriff auf die Kamera lässt sich kein QR-Code scannen. Du kannst den Link auch ins Feld «Server-Adresse» einfügen.' : 'Die Kamera lässt sich nicht starten.',
                      textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)))),
        ),
        Positioned(
          left: 16,
          right: 16,
          bottom: 24,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(8)),
            child: Text(_fremd ? 'Das ist kein Einladungslink. Den QR-Code findest du in der Web-App unter «Mein Konto», Karte «Mit der App verbinden».' : 'QR-Code aus «Mit der App verbinden» der Web-App scannen.',
                textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 16)),
          ),
        ),
      ]),
    );
  }
}
