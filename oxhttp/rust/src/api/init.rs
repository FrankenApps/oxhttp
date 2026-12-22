//! Library initialization, including the Android platform context.

/// Installs the logger that forwards to Dart and sets up backtraces; called by frb when
/// the library is initialized.
#[flutter_rust_bridge::frb(init)]
pub fn init_app() {
    crate::utils::logger::install();
    setup_backtrace();
}

/// Records the backtraces of panics and errors, unless `RUST_BACKTRACE` is already set.
// The same function of frb requires its `user-utils` feature, which adds unused crates.
fn setup_backtrace() {
    if std::env::var_os("RUST_BACKTRACE").is_none() {
        std::env::set_var("RUST_BACKTRACE", "1");
    }
    flutter_rust_bridge::PanicBacktrace::setup();
}

/// JNI entry points that initialize the Android context for `rustls-platform-verifier`.
#[cfg(target_os = "android")]
mod init_android_context {
    use std::{
        os::raw::c_void,
        sync::{
            atomic::{AtomicBool, Ordering},
            Arc, OnceLock,
        },
    };

    use jni::{
        jni_mangle,
        objects::{JClass, JObject},
        refs::Global,
        EnvUnowned,
    };

    /// Keeps the application context alive for the lifetime of the process.
    static CTX: OnceLock<Arc<Global<JObject>>> = OnceLock::new();
    /// Whether the Android context was initialized.
    static INITIALIZED: AtomicBool = AtomicBool::new(false);

    /// Initializes `ndk_context` and `rustls-platform-verifier` once per process.
    #[jni_mangle("de.frankenapps.oxhttp_flutter.OxHttpFlutterPlugin")]
    pub extern "system" fn init_android<'caller>(
        mut unowned_env: EnvUnowned<'caller>,
        _class: JClass<'caller>,
        context: JObject<'caller>,
    ) {
        unowned_env
            .with_env(|env| {
                // ndk_context aborts if initialized twice, and every FlutterEngine
                // (e.g. a background isolate) attaches the plugin. `swap` lets only
                // the first attach initialize, even when engines attach concurrently.
                if INITIALIZED.swap(true, Ordering::AcqRel) {
                    return Ok::<(), jni::errors::Error>(());
                }

                let jvm = env.get_java_vm().expect("Failed to get Java VM.");
                let jvm_pointer = jvm.get_raw() as *mut c_void;

                let global_ref = Arc::new(env.new_global_ref(&context)?);
                let _ = CTX.set(global_ref.clone());

                unsafe {
                    ndk_context::initialize_android_context(
                        jvm_pointer,
                        global_ref.as_obj().as_raw() as _,
                    );
                }

                rustls_platform_verifier::android::init_with_env(env, context)?;

                Ok::<(), jni::errors::Error>(())
            })
            .resolve::<jni::errors::ThrowRuntimeExAndDefault>();
    }

    /// Called when an engine detaches; keeps the process-global context.
    #[jni_mangle("de.frankenapps.oxhttp_flutter.OxHttpFlutterPlugin")]
    pub unsafe extern "system" fn deinit_android<'caller>(
        mut _unowned_env: EnvUnowned<'caller>,
        _class: JClass<'caller>,
    ) {
        // Other engines still use the process-global context, and a re-attach
        // would not initialize it again.
    }
}
