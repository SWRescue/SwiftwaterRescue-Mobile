package ch.swiftwaterrescue.sys

import android.content.Context
import android.hardware.GeomagneticField
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.location.LocationManager
import android.hardware.display.DisplayManager
import android.view.Display
import android.view.Surface
import io.flutter.plugin.common.EventChannel

// Richtungskegel (Issue #317): Kompassrichtung des Geräts in Grad ab geografisch Nord, im Uhrzeigersinn, bezogen auf den oberen Bildschirmrand
// (die Drehung des Bildschirms ist eingerechnet). Quelle ist der Rotationsvektor des Systems (Sensorfusion aus Magnetometer, Beschleunigung und
// Kreisel), ohne ihn das Geomagnetfeld allein. Die Missweisung kommt aus GeomagneticField am zuletzt bekannten Standort (in der Schweiz rund 3°).
// Gesendet wird nur bei einer Änderung ab 1°, höchstens etwa 30-mal pro Sekunde; ohne Sensor endet der Strom mit einem Fehler.
class Heading(private val ctx: Context) : EventChannel.StreamHandler, SensorEventListener {
    private val sm = ctx.getSystemService(Context.SENSOR_SERVICE) as SensorManager
    private var sink: EventChannel.EventSink? = null
    private var last = Double.NaN
    private var lastMs = 0L
    private var decl = 0f
    private val rot = FloatArray(9)
    private val remap = FloatArray(9)
    private val ori = FloatArray(3)

    override fun onListen(args: Any?, events: EventChannel.EventSink) {
        val s = sm.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR) ?: sm.getDefaultSensor(Sensor.TYPE_GEOMAGNETIC_ROTATION_VECTOR)
        if (s == null) {
            events.error("none", "Kein Kompass", null)
            events.endOfStream()
            return
        }
        sink = events
        last = Double.NaN
        decl = declination()
        sm.registerListener(this, s, SensorManager.SENSOR_DELAY_UI)
    }

    override fun onCancel(args: Any?) {
        sm.unregisterListener(this)
        sink = null
    }

    @Suppress("MissingPermission")
    private fun declination(): Float = try {
        val lm = ctx.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        val l = lm.getProviders(true).mapNotNull { lm.getLastKnownLocation(it) }.maxByOrNull { it.time }
        if (l == null) 0f else GeomagneticField(l.latitude.toFloat(), l.longitude.toFloat(), l.altitude.toFloat(), System.currentTimeMillis()).declination
    } catch (_: Exception) {
        0f // ohne Standortberechtigung: magnetisch Nord
    }

    // Anwendungskontext hat kein eigenes Display (ctx.display würfe ab Android 11): Drehung des Hauptbildschirms über den DisplayManager
    private fun screenRot(): Int =
        (ctx.getSystemService(Context.DISPLAY_SERVICE) as DisplayManager).getDisplay(Display.DEFAULT_DISPLAY)?.rotation ?: Surface.ROTATION_0

    override fun onSensorChanged(e: SensorEvent) {
        val k = sink ?: return
        val now = System.currentTimeMillis()
        if (now - lastMs < 33) return
        SensorManager.getRotationMatrixFromVector(rot, e.values)
        val (x, y) = when (screenRot()) {
            Surface.ROTATION_90 -> SensorManager.AXIS_Y to SensorManager.AXIS_MINUS_X
            Surface.ROTATION_180 -> SensorManager.AXIS_MINUS_X to SensorManager.AXIS_MINUS_Y
            Surface.ROTATION_270 -> SensorManager.AXIS_MINUS_Y to SensorManager.AXIS_X
            else -> SensorManager.AXIS_X to SensorManager.AXIS_Y
        }
        SensorManager.remapCoordinateSystem(rot, x, y, remap)
        SensorManager.getOrientation(remap, ori)
        val h = ((Math.toDegrees(ori[0].toDouble()) + decl) % 360 + 360) % 360
        if (!last.isNaN() && Math.abs((h - last + 540) % 360 - 180) < 1) return
        last = h
        lastMs = now
        k.success(h)
    }

    override fun onAccuracyChanged(s: Sensor?, a: Int) {}
}
