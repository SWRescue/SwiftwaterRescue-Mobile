// Seiten der Web-App in der App (Verwaltung, «Meine Einsätze», Rechtliches) in einer WebView statt im Browser, ohne eigene Anmeldung:
// Vor dem ersten Skript der Seite setzt die App den Anmeldeschlüssel des Kontos (localStorage sw_token). Fremde Adressen (Navigation,
// Telefon, Mail, fremde Seiten) öffnen sich ausserhalb, der Schlüssel bleibt beim Backend. «Zur Einsatz-App» führt zurück zur Karte.
// Dateien, die die Web-App im Browser erzeugt (AAR Word/PDF, CSV), gibt sie über swSave an die App, die sie zum Teilen bzw. Speichern anbietet.
// Abmelden in der Web-App meldet das Konto in der App ab (swLogout). Ein neuer Alarm schliesst die Seite, damit er auf der Karte erscheint.
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../aufraeumen.dart';
import '../api.dart';
import '../push.dart';
import '../service.dart';
import 'rundgang.dart';
import 'store.dart';
import '../i18n.dart';
import '../neu/bruecke.dart';
import '../neu/sitzung.dart';

/// Speicher der Webansicht leeren (localStorage mit dem Erneuerungstoken, Cookies, Cache): beim Abmelden und beim
/// Entfernen eines Konten. Der Speicher gilt für alle Konten; die Webansicht eines anderen Kontos erhält ihr Token beim
/// nächsten Öffnen wieder.
Future<void> webSpeicherLeeren() async {
  try {
    await CookieManager.instance().deleteAllCookies();
  } catch (_) {}
  try {
    await WebStorageManager.instance().deleteAllData();
  } catch (_) {}
  try {
    await InAppWebViewController.clearAllCache();
  } catch (_) {}
}

/// Rundgang aus einer Adresse der Web-App (`o/{Organisation}/rundgang/{Kennung}`), z. B. aus dem Kalender; sonst null
String? rundgangAusAdresse(Uri u) {
  final t = u.pathSegments.where((x) => x.isNotEmpty).toList(), n = t.length;
  return n >= 4 && t[n - 4] == 'o' && t[n - 2] == 'rundgang' && RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(t[n - 1]) ? t[n - 1] : null;
}

class WebPage extends StatefulWidget {
  const WebPage({super.key, required this.s, required this.page});
  final IncStore s;
  final String page; // relativ zum Web-Ordner, z. B. admin.html#meine
  @override
  State<WebPage> createState() => _WebState();
}

class _WebState extends State<WebPage> {
  InAppWebViewController? _c;
  double _prog = 0;
  bool _gone = false, _rundgang = false;
  ModalRoute<dynamic>? _route;
  late final Uri _origin = Uri.parse(widget.s.acc.base);
  late final Object? _alarm0 = widget.s.alarm;

  /// Konto auf einem neuen Server (ADR 0043): Web-App mit eigener Sitzung der Webansicht (NT-11)
  late final Bruecke? _neu = istNeu(widget.s.acc.token) ? Bruecke.fuer(widget.s.acc.base, widget.s.acc.token) : null;
  String? _neuToken;
  String? _fehler;

  @override
  void initState() {
    super.initState();
    widget.s.addListener(_onStore);
    if (_neu != null) _neuLaden();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  Future<void> _neuLaden() async {
    try {
      final t = await _neu!.webansicht();
      if (mounted) setState(() => _neuToken = t);
    } catch (e) {
      if (mounted) setState(() => _fehler = e is ApiError ? e.message : '$e');
    }
  }

  @override
  void dispose() {
    widget.s.removeListener(_onStore);
    super.dispose();
  }

  /// neuer Alarm oder Anmeldung ungültig: zurück zur Karte (die Einsatz-App zeigt den Alarm bzw. meldet ab)
  void _onStore() {
    final s = widget.s;
    if ((s.alarm != null && s.alarm != _alarm0) || s.unauth) _close();
  }

  void _close() {
    if (_gone || !mounted) return;
    _gone = true;
    final r = _route;
    if (r == null || !r.isActive) return;
    // Ein Rundgang aus dem Kalender liegt darüber und schliesst mit
    Navigator.of(context)
      ..popUntil((x) => identical(x, r))
      ..pop();
  }

  /// Ein Rundgang aus dem Kalender öffnet sich in der App: Nur dort geht die Kontrolle auch ohne Netz.
  Future<void> _besucht(InAppWebViewController c, Uri? u) async {
    final id = u == null || !_same(u) ? null : rundgangAusAdresse(u);
    if (id == null || _rundgang || _gone || _neu == null) return;
    _rundgang = true;
    if (await c.canGoBack()) await c.goBack(); // darunter bleibt der Kalender
    if (mounted && !_gone) await Navigator.of(context).push(MaterialPageRoute(builder: (_) => RundgangSeite(s: widget.s, id: id)));
    _rundgang = false;
  }

  bool _same(Uri u) => u.scheme == _origin.scheme && u.host == _origin.host && u.port == _origin.port;

  /// «Zur Einsatz-App»: Web-Ordner selbst oder index.html
  bool _isApp(Uri u) => _same(u) && (u.path == _origin.path || u.path == '${_origin.path}index.html');

  String get _js {
    final o = _origin;
    final origin = jsonEncode('${o.scheme}://${o.host}${o.hasPort && o.port != 80 && o.port != 443 ? ':${o.port}' : ''}');
    if (_neu != null) {
      // neue Web-App: Erneuerungstoken der Webansicht nur beim ersten Laden setzen, danach erneuert sie ihn selbst
      return '(function(){try{if(location.origin!==$origin||sessionStorage.getItem("sw.app"))return;sessionStorage.setItem("sw.app","1");localStorage.setItem("sw.erneuerungstoken",${jsonEncode(_neuToken)})}catch(e){}})();';
    }
    return '(function(){try{if(location.origin!==$origin)return;localStorage.setItem("sw_token",${jsonEncode(widget.s.acc.token)})}catch(e){}})();';
  }

  Future<bool> _external(Uri u) async {
    try {
      return await launchUrl(u, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  /// Abmelden in der Web-App: Die Route logout hat die Sitzung der App schon beendet, das Konto gilt als abgemeldet.
  Future<void> _logout() async {
    if (_gone) return;
    _gone = true;
    final a = widget.s.acc;
    await pushForget(a);
    await kontoAbmelden(a.id);
    await webSpeicherLeeren();
    await syncService();
    if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  }

  /// Datei aus der Web-App (Name, Typ, Base64) zum Teilen bzw. Speichern anbieten
  Future<void> _save(List<dynamic> a) async {
    if (a.length < 3 || a[0] is! String || a[2] is! String) return;
    final name = (a[0] as String).replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    try {
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/$name');
      await f.writeAsBytes(base64Decode(a[2] as String));
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(f.path, mimeType: a[1] is String ? a[1] as String : null)],
          title: name,
        ),
      );
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$name konnte nicht gespeichert werden.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (did, _) async {
        if (did) return;
        if (_c != null && await _c!.canGoBack()) {
          await _c!.goBack();
        } else {
          _close();
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0B3A5B),
        body: SafeArea(
          child: _neu != null && _neuToken == null
              ? Center(
                  child: _fehler == null
                      ? const CircularProgressIndicator()
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(_fehler!, style: const TextStyle(color: Colors.white)),
                            const SizedBox(height: 12),
                            OutlinedButton(onPressed: _close, child: const Text('Schliessen')),
                          ],
                        ),
                )
              : Stack(
                  children: [
                    InAppWebView(
                      initialUrlRequest: URLRequest(url: WebUri('${widget.s.acc.base}${_neu?.webPfad(widget.page) ?? widget.page}')),
                      initialUserScripts: UnmodifiableListView([UserScript(source: _js, injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START)]),
                      initialSettings: InAppWebViewSettings(
                        applicationNameForUserAgent: appUa,
                        javaScriptEnabled: true,
                        domStorageEnabled: true,
                        databaseEnabled: true,
                        useShouldOverrideUrlLoading: true,
                        supportMultipleWindows: false,
                        javaScriptCanOpenWindowsAutomatically: true,
                        isInspectable: false,
                        allowsBackForwardNavigationGestures: true,
                      ),
                      onWebViewCreated: (c) {
                        _c = c;
                        c.addJavaScriptHandler(handlerName: 'swLogout', callback: (_) => _logout());
                        c.addJavaScriptHandler(handlerName: 'swUnauth', callback: (_) => _close());
                        c.addJavaScriptHandler(handlerName: 'swSave', callback: _save);
                      },
                      // Die Web-App wechselt Seiten ohne neues Laden, darum hier und nicht in shouldOverrideUrlLoading
                      onUpdateVisitedHistory: (c, u, _) => _besucht(c, u),
                      onProgressChanged: (_, p) => setState(() => _prog = p / 100),
                      shouldOverrideUrlLoading: (c, nav) async {
                        final u = nav.request.url;
                        if (u == null) return NavigationActionPolicy.ALLOW;
                        if (_isApp(u)) {
                          _close();
                          return NavigationActionPolicy.CANCEL;
                        }
                        if ((u.scheme == 'http' || u.scheme == 'https') && _same(u)) return NavigationActionPolicy.ALLOW;
                        if (u.scheme == 'about' || u.scheme == 'data' || u.scheme == 'blob') return NavigationActionPolicy.ALLOW;
                        await _external(u);
                        return NavigationActionPolicy.CANCEL;
                      },
                      // target="_blank": eigene Seiten (Rechtliches, öffentliche Ansicht) in derselben WebView, fremde ausserhalb
                      onCreateWindow: (c, req) async {
                        final u = req.request.url;
                        if (u == null) return false;
                        if (_isApp(u)) {
                          _close();
                        } else if (_same(u)) {
                          await c.loadUrl(urlRequest: URLRequest(url: u));
                        } else {
                          await _external(u);
                        }
                        return false;
                      },
                    ),
                    if (_prog < 1) Positioned(top: 0, left: 0, right: 0, child: LinearProgressIndicator(value: _prog, minHeight: 2)),
                  ],
                ),
        ),
      ),
    );
  }
}
