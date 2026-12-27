// Kanal zum Plugin (android/…/SwSysPlugin.kt). Als Plugin registriert Flutter ihn in jeder Engine, also auch im Isolate des Vordergrunddienstes.
import 'package:flutter/services.dart';

const swSys = MethodChannel('ch.swiftwaterrescue/sys');

/// Kompass (Issue #317, Heading.kt bzw. Heading.swift): Grad ab Nord im Uhrzeigersinn, bezogen auf den oberen Bildschirmrand
const swHeading = EventChannel('ch.swiftwaterrescue/heading');

/// Material, mit dem das System die App geöffnet hat (NFC-Tag unter Android, Link `swiftwaterrescue://material` auf beiden Systemen):
/// «da» meldet es der laufenden App, «holen» liefert die Adresse einmal.
const swMaterial = MethodChannel('ch.swiftwaterrescue/material');
