package ch.swiftwaterrescue.sys

import android.Manifest
import android.annotation.SuppressLint
import android.app.PendingIntent
import android.bluetooth.BluetoothManager
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import org.json.JSONObject

// Fahrzeuge mit BLE-Beacons (Issue #177): iBeacons erkennen (Herstellerdaten von Apple 0x004C, Typ 0x02 0x15, UUID, Major, Minor, Sendeleistung).
// scan: kurzer aktiver Scan (im Einsatz, «Beacon einlernen»), Ergebnis je Beacon mit dem stärksten Signal.
// watch: stromsparender Hintergrund-Scan über PendingIntent mit Hardware-Filter auf die UUIDs (SCAN_MODE_LOW_POWER). Der Bluetooth-Chip filtert
// selbst; das System weckt nur den Empfänger BeaconReceiver, der die Sichtung in SharedPreferences ablegt. Die App holt sie mit pending ab
// (Vordergrunddienst bei jeder Abfrage, App beim Start), der Standort kommt von dort. Ohne laufenden Prozess startet Android den Empfänger selbst.
// Batteriestand (Issue #224): DX-Smart sendet ihn im Frame «Device Info» als Service-Daten 0xFEAB (Byte 0 = Prozent, danach optional die
// MAC-Adresse in 6 Bytes). Alternativ Eddystone-TLM (Service-Daten 0xFEAA, Typ 0x20, Version 0x00, Bytes 2–3 = Spannung in mV, big-endian;
// 0 = nicht unterstützt). Der aktive Scan sucht beide mit und hängt sie über die Geräteadresse an das iBeacon desselben Geräts (batt und/oder mv).
object Beacons {
    private const val PREFS = "sw_beacons"
    private const val APPLE = 0x004C
    private val DX_INFO: ParcelUuid = ParcelUuid.fromString("0000FEAB-0000-1000-8000-00805F9B34FB")
    private val EDDY: ParcelUuid = ParcelUuid.fromString("0000FEAA-0000-1000-8000-00805F9B34FB")

    /** Eddystone-TLM (unverschlüsselt): Batteriespannung in mV oder null */
    fun parseTlm(r: ScanResult): Int? {
        val d = r.scanRecord?.getServiceData(EDDY) ?: return null
        if (d.size < 4 || d[0] != 0x20.toByte() || d[1] != 0x00.toByte()) return null
        val mv = ((d[2].toInt() and 0xFF) shl 8) or (d[3].toInt() and 0xFF)
        return if (mv in 1000..4000) mv else null
    }
    private val main = Handler(Looper.getMainLooper())

    fun permitted(c: Context): Boolean =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) c.checkSelfPermission(Manifest.permission.BLUETOOTH_SCAN) == PackageManager.PERMISSION_GRANTED
        else c.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED

    private fun scanner(c: Context) = try {
        val a = (c.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager).adapter
        if (a != null && a.isEnabled) a.bluetoothLeScanner else null
    } catch (_: Exception) {
        null
    }

    /** 0 = kein Bluetooth bzw. aus, 1 = an, aber keine Berechtigung, 2 = bereit */
    fun state(c: Context): Int = if (scanner(c) == null) 0 else if (permitted(c)) 2 else 1

    private fun hex(b: ByteArray, from: Int, n: Int) = (from until from + n).joinToString("") { "%02X".format(b[it]) }

    /** iBeacon aus den Herstellerdaten: {uuid, major, minor} oder null */
    fun parse(r: ScanResult): Triple<String, Int, Int>? {
        val d = r.scanRecord?.getManufacturerSpecificData(APPLE) ?: return null
        if (d.size < 23 || d[0].toInt() != 0x02 || d[1].toInt() != 0x15) return null
        val h = hex(d, 2, 16)
        val uuid = "${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}"
        val major = ((d[18].toInt() and 0xFF) shl 8) or (d[19].toInt() and 0xFF)
        val minor = ((d[20].toInt() and 0xFF) shl 8) or (d[21].toInt() and 0xFF)
        return Triple(uuid, major, minor)
    }

    /** Frame «Device Info» von DX-Smart: (MAC «AA:BB:…», Prozent) oder null; ohne MAC im Frame die Geräteadresse */
    fun parseBatt(r: ScanResult): Pair<String, Int>? {
        val d = r.scanRecord?.getServiceData(DX_INFO) ?: return null
        if (d.isEmpty()) return null
        val pct = d[0].toInt() and 0xFF
        if (pct > 100) return null
        val mac = if (d.size >= 7) (1..6).joinToString(":") { "%02X".format(d[it]) } else (r.device?.address ?: return null).uppercase()
        return Pair(mac, pct)
    }

    /** Filter auf iBeacons, je UUID einer (leer = alle iBeacons, für «Beacon einlernen») */
    private fun filters(uuids: List<String>): List<ScanFilter> {
        if (uuids.isEmpty()) return listOf(ScanFilter.Builder().setManufacturerData(APPLE, byteArrayOf(0x02, 0x15), byteArrayOf(-1, -1)).build())
        return uuids.mapNotNull { u ->
            val h = u.replace("-", "")
            if (h.length != 32) return@mapNotNull null
            val data = ByteArray(18)
            val mask = ByteArray(18) { -1 }
            data[0] = 0x02; data[1] = 0x15
            for (i in 0 until 16) data[2 + i] = h.substring(i * 2, i * 2 + 2).toInt(16).toByte()
            ScanFilter.Builder().setManufacturerData(APPLE, data, mask).build()
        }
    }

    /** Aktiver Scan für ms Millisekunden; Ergebnis über done: iBeacons (uuid, major, minor, rssi, dazu mac und batt, wenn dasselbe Gerät den
     *  Frame «Device Info» bzw. TLM sendet; TLM als mv) und Geräte, von denen nur diese Frames kamen (mac, batt und/oder mv, rssi) */
    @SuppressLint("MissingPermission")
    fun scan(c: Context, uuids: List<String>, ms: Long, done: (List<Map<String, Any>>) -> Unit) {
        val s = scanner(c)
        if (s == null || !permitted(c)) {
            done(emptyList()); return
        }
        val best = HashMap<String, MutableMap<String, Any>>()
        val addr = HashMap<String, String>() // Schlüssel des iBeacons → Geräteadresse
        val batt = HashMap<String, MutableMap<String, Any>>() // Geräteadresse → mac, batt, rssi
        val cb = object : ScanCallback() {
            override fun onScanResult(type: Int, r: ScanResult) {
                val a = r.device?.address?.uppercase() ?: ""
                parseBatt(r)?.let { (mac, pct) ->
                    val o = batt.getOrPut(a) { mutableMapOf("mac" to a, "rssi" to -127) }
                    o["mac"] = mac; o["batt"] = pct; o["rssi"] = maxOf(r.rssi, o["rssi"] as Int)
                }
                if (a.isNotEmpty()) parseTlm(r)?.let { mv ->
                    val o = batt.getOrPut(a) { mutableMapOf("mac" to a, "rssi" to -127) }
                    o["mv"] = mv; o["rssi"] = maxOf(r.rssi, o["rssi"] as Int)
                }
                val b = parse(r) ?: return
                val k = "${b.first}|${b.second}|${b.third}"
                if (a.isNotEmpty()) addr[k] = a
                val o = best[k]
                if (o == null || (o["rssi"] as Int) < r.rssi) best[k] = mutableMapOf("uuid" to b.first, "major" to b.second, "minor" to b.third, "rssi" to r.rssi)
            }

            override fun onBatchScanResults(rs: MutableList<ScanResult>) = rs.forEach { onScanResult(0, it) }
        }
        try {
            s.startScan(filters(uuids) + ScanFilter.Builder().setServiceData(DX_INFO, ByteArray(0)).build() + ScanFilter.Builder().setServiceData(EDDY, byteArrayOf(0x20), byteArrayOf(-1)).build(), ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_BALANCED).build(), cb)
        } catch (_: Exception) {
            done(emptyList()); return
        }
        main.postDelayed({
            try {
                s.stopScan(cb)
            } catch (_: Exception) {
            }
            val used = HashSet<String>()
            for ((k, o) in best) addr[k]?.let { a -> batt[a]?.let { b -> o["mac"] = b["mac"]!!; b["batt"]?.let { o["batt"] = it }; b["mv"]?.let { o["mv"] = it }; used.add(a) } }
            done(best.values.map { it.toMap() } + batt.filterKeys { it !in used }.values.map { it.toMap() })
        }, ms)
    }

    private fun pi(c: Context): PendingIntent {
        val i = Intent(c, BeaconReceiver::class.java).setAction("ch.swiftwaterrescue.sys.BEACON")
        val f = PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0)
        return PendingIntent.getBroadcast(c, 4714, i, f)
    }

    /** Hintergrund-Scan auf diese UUIDs starten (leer = beenden). Gibt true zurück, wenn er läuft. */
    @SuppressLint("MissingPermission")
    fun watch(c: Context, uuids: List<String>): Boolean {
        val s = scanner(c)
        val sp = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val key = uuids.sorted().joinToString(",")
        if (s == null || !permitted(c)) {
            sp.edit().remove("watch").apply(); return false
        }
        if (uuids.isEmpty()) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) try {
                s.stopScan(pi(c))
            } catch (_: Exception) {
            }
            sp.edit().remove("watch").apply(); return false
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false // Scan über PendingIntent erst ab Android 8
        // läuft schon: nicht bei jeder Abfrage neu starten (Android erlaubt höchstens 5 Starts in 30 s). Nach einem Neustart des Geräts oder
        // «Beenden erzwingen» ist der Scan weg, deshalb spätestens nach einer Stunde neu anmelden.
        if (sp.getString("watch", null) == key && System.currentTimeMillis() - sp.getLong("watch_at", 0) < 3600_000) return true
        return try {
            try {
                s.stopScan(pi(c))
            } catch (_: Exception) {
            }
            s.startScan(filters(uuids), ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_POWER).setCallbackType(ScanSettings.CALLBACK_TYPE_ALL_MATCHES).build(), pi(c))
            sp.edit().putString("watch", key).putLong("watch_at", System.currentTimeMillis()).apply(); true
        } catch (_: Exception) {
            false
        }
    }

    /** Fahrten ausserhalb von Einsätzen erkennen (nur mit Zustimmung, lib/fahrtwache.dart): Der Empfänger startet dann den Dienst der App */
    fun fahrten(c: Context, an: Boolean) {
        c.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putBoolean("fahrten", an).apply()
    }

    /** Nicht losgefahren: so lange den Dienst nicht wieder starten (das Fahrzeug steht z. B. nebenan) */
    fun fahrtPause(c: Context, ms: Long) {
        c.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putLong("fahrt_ab", if (ms > 0) System.currentTimeMillis() + ms else 0).apply()
    }

    /**
     * Beacon in der Nähe: den Vordergrunddienst der App starten, der dann kurz misst. Aus dem Hintergrund erlaubt Android das nur mit
     * Standort «Immer» und z. B. der Ausnahme von der Akku-Optimierung; sonst bleibt es bei der abgelegten Sichtung.
     */
    fun fahrtStarten(c: Context) {
        val sp = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (!sp.getBoolean("fahrten", false)) return
        val now = System.currentTimeMillis()
        val weg = now - sp.getLong("fahrt_gesehen", 0) > 10 * 60_000 // neue Annäherung: Pause vergessen
        sp.edit().putLong("fahrt_gesehen", now).apply()
        if (!weg && now < sp.getLong("fahrt_ab", 0)) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && c.checkSelfPermission(Manifest.permission.ACCESS_BACKGROUND_LOCATION) != PackageManager.PERMISSION_GRANTED) return
        if (c.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) return
        // höchstens ein Start je Minute; läuft der Dienst schon, holt er die Sichtungen bei der nächsten Abfrage ab
        sp.edit().putLong("fahrt_ab", now + 60_000).apply()
        try {
            val i = Intent().setClassName(c, "id.flutter.flutter_background_service.BackgroundService")
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) c.startForegroundService(i) else c.startService(i)
        } catch (_: Exception) {
        }
    }

    /** Sichtung ablegen: je Beacon die letzte (Zeitpunkt in s, stärkstes Signal innerhalb einer Minute) */
    fun store(c: Context, uuid: String, major: Int, minor: Int, rssi: Int) {
        val sp = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val o = try {
            JSONObject(sp.getString("pending", "{}") ?: "{}")
        } catch (_: Exception) {
            JSONObject()
        }
        val k = "$uuid|$major|$minor"
        val now = System.currentTimeMillis() / 1000
        val p = o.optJSONObject(k)
        if (p != null && now - p.optLong("at") < 60 && p.optInt("rssi") >= rssi) return
        o.put(k, JSONObject().put("uuid", uuid).put("major", major).put("minor", minor).put("rssi", rssi).put("at", now))
        sp.edit().putString("pending", o.toString()).apply()
    }

    /** abgelegte Sichtungen abholen und löschen */
    fun pending(c: Context): List<Map<String, Any>> {
        val sp = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val o = try {
            JSONObject(sp.getString("pending", "{}") ?: "{}")
        } catch (_: Exception) {
            JSONObject()
        }
        sp.edit().remove("pending").apply()
        return o.keys().asSequence().mapNotNull { k ->
            val p = o.optJSONObject(k) ?: return@mapNotNull null
            mapOf("uuid" to p.optString("uuid"), "major" to p.optInt("major"), "minor" to p.optInt("minor"), "rssi" to p.optInt("rssi"), "at" to p.optLong("at"))
        }.toList()
    }
}

/** Empfänger des Hintergrund-Scans: legt die Sichtungen ab und startet für die Erkennung von Fahrten den Dienst; gesendet wird von der App */
class BeaconReceiver : BroadcastReceiver() {
    override fun onReceive(c: Context, i: Intent) {
        @Suppress("DEPRECATION")
        val rs: List<ScanResult> = (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) i.getParcelableArrayListExtra("android.bluetooth.le.extra.LIST_SCAN_RESULT", ScanResult::class.java)
        else i.getParcelableArrayListExtra("android.bluetooth.le.extra.LIST_SCAN_RESULT")) ?: return
        for (r in rs) {
            val b = Beacons.parse(r) ?: continue
            Beacons.store(c, b.first, b.second, b.third, r.rssi)
        }
        Beacons.fahrtStarten(c)
    }
}
