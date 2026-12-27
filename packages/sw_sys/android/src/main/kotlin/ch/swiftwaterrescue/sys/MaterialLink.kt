package ch.swiftwaterrescue.sys

import android.app.Activity
import android.content.Intent
import android.nfc.NdefMessage
import android.nfc.NfcAdapter
import android.os.Build
import android.os.Bundle

/**
 * Adresse eines Materials, mit der das System die App geöffnet hat (NFC-Tag oder Link aus dem Browser). Sie wartet hier, bis die App sie
 * abholt: Beim Start aus dem Nichts läuft Dart noch nicht. Geprüft wird sie erst dort (lib/materiallink.dart).
 */
object MaterialLink {
    private var offen: String? = null

    /** Meldet der App mit Oberfläche, dass etwas bereitliegt */
    var melden: (() -> Unit)? = null

    fun da(adresse: String) {
        offen = adresse
        melden?.invoke()
    }

    fun holen(): String? = offen.also { offen = null }
}

/** Ohne eigene Anzeige: Adresse merken, App nach vorne holen, fertig */
abstract class MaterialStartActivity : Activity() {
    protected abstract fun adresse(i: Intent): String?

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val a = try {
            adresse(intent)
        } catch (_: RuntimeException) { // beschädigte oder untergeschobene Daten
            null
        }
        if (a != null && a.length <= 2000) MaterialLink.da(a)
        packageManager.getLaunchIntentForPackage(packageName)?.let { startActivity(it) }
        finish()
    }
}

/** NFC-Tag mit dem Typ ch.swiftwaterrescue:material: Die Adresse steht im zweiten Eintrag */
class MaterialTagActivity : MaterialStartActivity() {
    override fun adresse(i: Intent): String? {
        if (i.action != NfcAdapter.ACTION_NDEF_DISCOVERED) return null
        val m: List<NdefMessage> = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            i.getParcelableArrayExtra(NfcAdapter.EXTRA_NDEF_MESSAGES, NdefMessage::class.java)?.toList()
        } else {
            @Suppress("DEPRECATION")
            i.getParcelableArrayExtra(NfcAdapter.EXTRA_NDEF_MESSAGES)?.filterIsInstance<NdefMessage>()
        }.orEmpty()
        return m.flatMap { it.records.toList() }.mapNotNull { it.toUri() }.firstOrNull { it.scheme == "https" || it.scheme == "http" }?.toString()
    }
}

/** Link swiftwaterrescue://material?adresse=… aus dem Browser */
class MaterialLinkActivity : MaterialStartActivity() {
    override fun adresse(i: Intent): String? = if (i.action == Intent.ACTION_VIEW) i.dataString else null
}
