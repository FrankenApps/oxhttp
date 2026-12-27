package de.frankenapps.oxhttp_flutter

import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result

/** Loads the Rust library and gives it access to the Java VM. */
class OxHttpFlutterPlugin : FlutterPlugin, MethodCallHandler {
    companion object {
        /** Loads `liboxhttp.so` when the plugin class is loaded. */
        init {
            System.loadLibrary("oxhttp")
        }
    }

    /** Stores the Java VM for the Rust library; see `init.rs`. */
    private external fun initAndroid()

    /** Initializes the Rust library, also if another engine already did. */
    override fun onAttachedToEngine(flutterPluginBinding: FlutterPlugin.FlutterPluginBinding) {
        initAndroid()
    }

    /** Nothing to clean up: other engines still use the Rust library. */
    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {}

    /** Not used: the plugin has no method channel. */
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        throw NotImplementedError()
    }
}
