//! Internal helpers.
pub(crate) mod cookie_jar;
pub(crate) mod logger;
pub(crate) mod socket_addr;
#[cfg_attr(not(target_os = "android"), allow(dead_code))]
pub(crate) mod tls;
