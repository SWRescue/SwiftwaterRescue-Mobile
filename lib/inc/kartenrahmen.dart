// Kartenknöpfe und Personeninfo: Anordnung, die auf jedem Bildschirm ganz im Bild bleibt.
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Kartenknöpfe in einer oder mehreren Spalten, die erste rechts aussen. Sind es mehr, als in die Höhe passen, rollt die Fläche;
/// ein Pfeil zeigt, in welcher Richtung noch Knöpfe folgen.
class KnopfRolle extends StatefulWidget {
  const KnopfRolle({super.key, required this.hoehe, required this.spalten, required this.knoepfe});
  final double hoehe;
  final int spalten;
  final List<Widget> knoepfe;

  @override
  State<KnopfRolle> createState() => _KnopfRolleState();
}

class _KnopfRolleState extends State<KnopfRolle> {
  bool _oben = false, _unten = false;

  bool _stand(ScrollMetrics m) {
    final oben = m.extentBefore > 4, unten = m.extentAfter > 4;
    if (oben != _oben || unten != _unten) {
      WidgetsBinding.instance
        ..addPostFrameCallback((_) {
          if (mounted) {
            setState(() {
              _oben = oben;
              _unten = unten;
            });
          }
        })
        ..scheduleFrame();
    }
    return false;
  }

  Widget _pfeil(IconData icon, String k) => IgnorePointer(
      child: Container(
          key: Key(k),
          width: 28,
          height: 18,
          decoration: BoxDecoration(color: Colors.black.withValues(alpha: .75), borderRadius: BorderRadius.circular(9)),
          child: Icon(icon, size: 18, color: Colors.white)));

  @override
  Widget build(BuildContext context) {
    final n = widget.knoepfe.length, je = (n / widget.spalten).ceil();
    final spalten = [
      for (var i = 0; i < n; i += je) Column(mainAxisSize: MainAxisSize.min, children: widget.knoepfe.sublist(i, math.min(n, i + je))),
    ];
    return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: widget.hoehe),
        child: Stack(alignment: Alignment.centerRight, children: [
          NotificationListener<ScrollMetricsNotification>(
              onNotification: (x) => _stand(x.metrics),
              child: NotificationListener<ScrollNotification>(
                  onNotification: (x) => _stand(x.metrics),
                  child: SingleChildScrollView(
                      // Rand für die Zahl oben rechts am Knopf
                      padding: const EdgeInsets.only(right: 4),
                      child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
                        for (final (i, x) in spalten.reversed.indexed) Padding(padding: EdgeInsets.only(left: i == 0 ? 0 : 8), child: x),
                      ])))),
          if (_oben) Positioned(top: 0, right: 14, child: _pfeil(Icons.keyboard_arrow_up, 'knoepfe-oben')),
          if (_unten) Positioned(bottom: 0, right: 14, child: _pfeil(Icons.keyboard_arrow_down, 'knoepfe-unten')),
        ]));
  }
}

/// Lage der Personeninfo: über dem Marker, sonst darunter, immer ganz im Bild. Links bleibt die Spalte mit Menü und Notruf frei,
/// rechts die Kartenknöpfe, sofern die Breite reicht.
class PinfoLage extends SingleChildLayoutDelegate {
  const PinfoLage(this.marker);
  final Offset marker;
  static const _links = 72.0, _rechts = 72.0, _oben = 64.0, _rand = 8.0, _abstand = 22.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => BoxConstraints(
      minWidth: math.min(200, math.max(0, constraints.maxWidth - _links - _rand)),
      maxWidth: math.min(280, math.max(0, constraints.maxWidth - _links - _rand)),
      maxHeight: math.min(340, math.max(0, constraints.maxHeight - _oben - _rand)));

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final frei = size.width - _links - _rechts >= childSize.width ? _rechts : _rand;
    final x = (marker.dx - childSize.width / 2).clamp(_links, math.max(_links, size.width - frei - childSize.width)).toDouble();
    final ueber = marker.dy - _abstand - childSize.height, unter = math.max(_oben, marker.dy + _abstand);
    final max = math.max(_oben, size.height - _rand - childSize.height);
    final y = ueber >= _oben ? ueber : (unter <= max ? unter : max);
    return Offset(x, math.min(y, max));
  }

  @override
  bool shouldRelayout(PinfoLage alt) => alt.marker != marker;
}
