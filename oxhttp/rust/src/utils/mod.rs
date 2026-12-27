//! Internal helpers.
#[cfg(target_os = "android")]
pub(crate) mod android_verifier;
pub(crate) mod blocking;
pub(crate) mod connection_error;
pub(crate) mod cookie_jar;
pub(crate) mod file_body;
pub(crate) mod last_read;
pub(crate) mod logger;
pub(crate) mod new_file;
pub(crate) mod public_suffix;
pub(crate) mod response_body;
pub(crate) mod socket_addr;
pub(crate) mod system_proxy;
#[cfg(test)]
pub(crate) mod test_server;
pub(crate) mod tls;
