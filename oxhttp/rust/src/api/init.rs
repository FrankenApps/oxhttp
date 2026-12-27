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

/// The JNI entry point that gives the crate access to the Java VM.
#[cfg(target_os = "android")]
mod init_android {
    use jni::{jni_mangle, objects::JClass, EnvUnowned};

    /// Stores the Java VM for `JavaVM::singleton`. Can be called repeatedly.
    #[jni_mangle("de.frankenapps.oxhttp_flutter.OxHttpFlutterPlugin")]
    pub extern "system" fn init_android<'caller>(
        mut unowned_env: EnvUnowned<'caller>,
        _class: JClass<'caller>,
    ) {
        unowned_env
            .with_env(|env| env.get_java_vm().map(|_| ()))
            .resolve::<jni::errors::ThrowRuntimeExAndDefault>();
    }
}
