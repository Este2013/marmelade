package dev.este2013.marmelade

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothClass
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothServerSocket
import android.bluetooth.BluetoothSocket
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.LocationManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.Closeable
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

/**
 * Ways to another device where the two share no network: a Wi-Fi network this
 * phone makes for it, and Bluetooth.
 *
 * To the app, a connection over Bluetooth stays an ordinary one. What another
 * device sends is passed on to the server the app runs on this phone, and to
 * reach another device the app connects to a port here that leads there. So
 * encryption and pairing are the same as over Wi-Fi, and nothing here looks at
 * what goes through.
 */
object NearbyLinks {
    private const val PERMISSION_REQUEST = 4204

    // The same in bluetooth_link.cpp. It is how the two find each other among
    // everything else a device offers.
    private val SERVICE = UUID.fromString("5f3c9a52-7d0e-4c1b-9b1a-6d61726d656c")

    // Small, so that what the app has handed over is not far ahead of what the
    // other device has got.
    private const val BUFFER = 64 * 1024

    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var asked: ((Boolean) -> Unit)? = null

    fun register(activity: Activity, messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "marmelade/links").apply {
            setMethodCallHandler { call, result ->
                attempt(result) { handle(activity, call, result) }
            }
        }
    }

    private fun attempt(result: MethodChannel.Result, step: () -> Unit) = try {
        step()
    } catch (error: Exception) {
        result.error("failed", error.message, null)
    }

    private fun handle(activity: Activity, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "startWifi" -> startWifi(activity, result)
            "stopWifi" -> {
                stopWifi()
                result.success(null)
            }
            "bluetoothStatus" -> bluetoothStatus(activity, call.arguments == true, result)
            "bluetoothDevices" -> result.success(bluetoothDevices(activity))
            "listenBluetooth" -> {
                listenBluetooth(activity, call.arguments as Int)
                result.success(null)
            }
            "connectBluetooth" -> result.success(connectBluetooth(activity, call.arguments as String))
            "stopBluetooth" -> {
                stopBluetooth()
                result.success(null)
            }
            "openBluetoothSettings" -> {
                activity.startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS))
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun Context.may(permission: String) =
        checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    // One question at a time: an earlier one still open is answered "no".
    private fun ask(activity: Activity, permissions: Array<String>, then: (Boolean) -> Unit) {
        asked?.invoke(false)
        asked = then
        activity.requestPermissions(permissions, PERMISSION_REQUEST)
    }

    /** Returns whether the answer was to a question asked here. */
    fun answered(requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode != PERMISSION_REQUEST) return false
        val then = asked
        asked = null
        then?.invoke(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
        return true
    }

    // ------------------------------------------------------------------ Wi-Fi

    private var hotspot: WifiManager.LocalOnlyHotspotReservation? = null
    private var starting = false

    private fun startWifi(activity: Activity, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            result.error("unsupported", null, null)
            return
        }
        hotspot?.let {
            result.success(describe(it))
            return
        }
        // Making a network counted as finding out where the phone is up to
        // Android 12, and had to be allowed as that.
        val permissions = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            arrayOf(Manifest.permission.NEARBY_WIFI_DEVICES)
        } else {
            arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)
        }
        if (!activity.may(permissions.first())) {
            ask(activity, permissions) { yes ->
                if (yes) {
                    attempt(result) { startWifi(activity, result) }
                } else {
                    result.error("denied", null, null)
                }
            }
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            val location = activity.getSystemService(Context.LOCATION_SERVICE) as LocationManager
            val on = Build.VERSION.SDK_INT < Build.VERSION_CODES.P || location.isLocationEnabled
            if (!on) {
                result.error("locationOff", null, null)
                return
            }
        }
        if (starting) {
            result.error("failed", "It is starting already.", null)
            return
        }
        starting = true
        try {
            wifi(activity).startLocalOnlyHotspot(
                object : WifiManager.LocalOnlyHotspotCallback() {
                    override fun onStarted(reservation: WifiManager.LocalOnlyHotspotReservation) {
                        starting = false
                        hotspot = reservation
                        val network = describe(reservation)
                        if (network == null) {
                            stopWifi()
                            result.error("failed", "It has no name.", null)
                        } else {
                            result.success(network)
                        }
                    }

                    override fun onStopped() {
                        hotspot = null
                        channel?.invokeMethod("wifiStopped", null)
                    }

                    override fun onFailed(reason: Int) {
                        starting = false
                        result.error("failed", "Android said $reason.", null)
                    }
                },
                main,
            )
        } catch (error: Exception) {
            starting = false
            throw error
        }
    }

    private fun stopWifi() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) hotspot?.close()
        hotspot = null
    }

    private fun wifi(context: Context) =
        context.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager

    @Suppress("DEPRECATION")
    private fun describe(network: WifiManager.LocalOnlyHotspotReservation): Map<String, String>? {
        val (name, password) = when {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.R ->
                network.softApConfiguration.let { it.ssid to it.passphrase }
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.O ->
                network.wifiConfiguration.let { it?.SSID to it?.preSharedKey }
            else -> null to null
        }
        return if (name == null) null else mapOf("name" to name, "password" to (password ?: ""))
    }

    private var follower: ConnectivityManager.NetworkCallback? = null

    /**
     * Has the app use a Wi-Fi network without internet, such as the one another
     * phone made. Android otherwise goes on over mobile data, where the other
     * device is not.
     */
    fun followWifi(context: Context, on: Boolean) {
        val connections = context.applicationContext
            .getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        follower?.let {
            follower = null
            connections.unregisterNetworkCallback(it)
            connections.bindProcessToNetwork(null)
        }
        if (!on) return
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                if (follower != this || connections.activeNetwork == network) return
                // A VPN is left alone: what it is for would go around it.
                val vpn = connections.getNetworkCapabilities(connections.activeNetwork)
                    ?.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
                if (vpn != true) connections.bindProcessToNetwork(network)
            }

            override fun onLost(network: Network) {
                if (connections.boundNetworkForProcess == network) connections.bindProcessToNetwork(null)
            }
        }
        follower = callback
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .build()
        connections.registerNetworkCallback(request, callback)
    }

    // -------------------------------------------------------------- Bluetooth

    private var server: BluetoothServerSocket? = null

    /** The ports here that lead to a device, by its address. */
    private val gateways = mutableMapOf<String, ServerSocket>()

    /** Every connection under way, to end them all. */
    private val open = mutableSetOf<Closeable>()

    private fun adapter(context: Context): BluetoothAdapter? =
        (context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter

    private fun bluetoothStatus(activity: Activity, mayAsk: Boolean, result: MethodChannel.Result) {
        val adapter = adapter(activity)
        when {
            adapter == null -> result.success("unsupported")
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                !activity.may(Manifest.permission.BLUETOOTH_CONNECT) ->
                if (mayAsk) {
                    ask(activity, arrayOf(Manifest.permission.BLUETOOTH_CONNECT)) { yes ->
                        if (yes) bluetoothStatus(activity, false, result) else result.success("denied")
                    }
                } else {
                    result.success("denied")
                }
            !adapter.isEnabled -> result.success("off")
            else -> result.success("ready")
        }
    }

    // Asked for before any of these is called.
    @SuppressLint("MissingPermission")
    private fun bluetoothDevices(context: Context): List<Map<String, String>> =
        adapter(context)?.bondedDevices.orEmpty()
            .filter {
                val kind = it.bluetoothClass?.majorDeviceClass
                kind == BluetoothClass.Device.Major.COMPUTER || kind == BluetoothClass.Device.Major.PHONE
            }
            .map {
                mapOf(
                    "address" to it.address,
                    "name" to (it.name ?: it.address),
                    "kind" to if (it.bluetoothClass?.majorDeviceClass == BluetoothClass.Device.Major.PHONE) {
                        "phone"
                    } else {
                        "computer"
                    },
                )
            }

    @SuppressLint("MissingPermission")
    @Synchronized
    private fun listenBluetooth(context: Context, port: Int) {
        if (server != null) return
        val listener = adapter(context)?.listenUsingRfcommWithServiceRecord("Marmelade", SERVICE) ?: return
        server = listener
        thread(name = "nearby bluetooth") {
            try {
                while (true) {
                    val device = listener.accept()
                    thread(name = "nearby bluetooth in") {
                        val app = Socket()
                        try {
                            app.connect(InetSocketAddress(InetAddress.getByName("127.0.0.1"), port), 5000)
                            join(app, device)
                        } catch (_: IOException) {
                            closeAll(app, device)
                        }
                    }
                }
            } catch (_: IOException) {
                // Closed, or Bluetooth was switched off.
            }
            synchronized(this) { if (server === listener) server = null }
            closeAll(listener)
        }
    }

    /** The port on this phone that leads to the device of that address. */
    @SuppressLint("MissingPermission")
    @Synchronized
    private fun connectBluetooth(context: Context, address: String): Int {
        gateways[address]?.let { if (!it.isClosed) return it.localPort }
        val device = adapter(context)?.getRemoteDevice(address) ?: throw IOException("no Bluetooth")
        val gateway = ServerSocket().apply {
            // What is accepted has the same.
            receiveBufferSize = BUFFER
            bind(InetSocketAddress(InetAddress.getByName("127.0.0.1"), 0), 8)
        }
        gateways[address] = gateway
        thread(name = "nearby bluetooth out") {
            try {
                // One at a time: Bluetooth has only one such connection between
                // two devices, and the next waits its turn.
                while (true) {
                    val app = gateway.accept()
                    var there: BluetoothSocket? = null
                    try {
                        there = device.createRfcommSocketToServiceRecord(SERVICE)
                        keep(there)
                        there.connect()
                        join(app, there)
                    } catch (_: IOException) {
                        closeAll(app, there)
                    }
                }
            } catch (_: IOException) {
                // Closed.
            } catch (_: SecurityException) {
                // Taken back in the settings meanwhile.
                closeAll(gateway)
            }
        }
        return gateway.localPort
    }

    private fun stopBluetooth() {
        val all = synchronized(this) {
            val all = open + gateways.values + listOfNotNull(server)
            open.clear()
            gateways.clear()
            server = null
            all
        }
        // Can wait for the radio, which the screen should not.
        thread(name = "nearby bluetooth off") { closeAll(*all.toTypedArray()) }
    }

    @Synchronized
    private fun keep(one: Closeable) = open.add(one)

    /**
     * Passes on what either sends, until one of them hangs up. Closes both, a
     * second later: what was sent last still arrives, and the other side is not
     * relied on to hang up as well.
     */
    private fun join(app: Socket, device: BluetoothSocket) {
        keep(app)
        keep(device)
        val first = CountDownLatch(1)
        val both = CountDownLatch(2)
        fun end() {
            first.countDown()
            both.countDown()
        }
        thread(name = "nearby bluetooth back") {
            copy({ device.inputStream }, { app.getOutputStream() })
            try {
                app.shutdownOutput()
            } catch (_: IOException) {
            }
            end()
        }
        thread(name = "nearby bluetooth there") {
            copy({ app.getInputStream() }, { device.outputStream })
            end()
        }
        first.await()
        both.await(1, TimeUnit.SECONDS)
        closeAll(app, device)
    }

    private fun copy(source: () -> InputStream, target: () -> OutputStream) {
        val buffer = ByteArray(16 * 1024)
        try {
            val from = source()
            val to = target()
            while (true) {
                val got = from.read(buffer)
                if (got < 0) return
                to.write(buffer, 0, got)
            }
        } catch (_: IOException) {
            // The same as the end.
        }
    }

    private fun closeAll(vararg all: Closeable?) {
        synchronized(this) { open.removeAll(all.filterNotNull().toSet()) }
        for (one in all) {
            try {
                one?.close()
            } catch (_: IOException) {
            }
        }
    }
}
