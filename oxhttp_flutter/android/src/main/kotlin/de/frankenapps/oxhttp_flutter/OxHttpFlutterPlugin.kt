package de.frankenapps.oxhttp_flutter

import android.content.Context
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result

/** Loads the Rust library and initializes its Android context for each Flutter engine. */
class OxHttpFlutterPlugin : FlutterPlugin, MethodCallHandler {
    companion object {
        /** Loads `liboxhttp.so` when the plugin class is loaded. */
        init {
            System.loadLibrary("oxhttp")
        }
    }

    /** Initializes the platform certificate verifier; see `init.rs`. */
    private external fun initAndroid(ctx: Context)

    /** Native counterpart of an engine detaching; keeps the process-wide context. */
    private external fun deinitAndroid()

    /** Initializes the native context with the application context. */
    override fun onAttachedToEngine(flutterPluginBinding: FlutterPlugin.FlutterPluginBinding) {
        initAndroid(flutterPluginBinding.applicationContext)
    }

    /** Notifies the native side that an engine detached. */
    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        deinitAndroid()
    }

    /** Not used: the plugin has no method channel. */
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        throw NotImplementedError()
    }
}
