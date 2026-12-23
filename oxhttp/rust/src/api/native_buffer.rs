//! Memory that Dart fills directly, for bytes that are too many to pass as an argument.
use crate::frb_generated::RustAutoOpaque;
use flutter_rust_bridge::frb;

/// Bytes on their way from Dart to Rust.
// frb copies byte arguments one by one, and on the Dart thread.
#[frb(opaque)]
pub struct NativeBuffer(Vec<u8>);

/// Creates a buffer of `length` zeros and returns it with its address, where Dart writes the
/// bytes before it passes the buffer on.
#[frb(sync)]
pub fn create_native_buffer(length: i64) -> (NativeBuffer, i64) {
    let mut bytes = vec![0; length as usize];
    let address = bytes.as_mut_ptr() as i64;
    (NativeBuffer(bytes), address)
}

/// Takes the bytes out of `buffer` without copying them; Dart must not use it anymore.
pub(crate) fn take(buffer: RustAutoOpaque<NativeBuffer>) -> Vec<u8> {
    std::mem::take(&mut buffer.try_write().unwrap().0)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn takes_the_bytes_written_to_the_address() {
        for bytes in [&b"content"[..], b""] {
            let (buffer, address) = create_native_buffer(bytes.len() as i64);
            // SAFETY: the buffer is alive and as long as `bytes`.
            unsafe { std::ptr::copy(bytes.as_ptr(), address as *mut u8, bytes.len()) };
            assert_eq!(take(RustAutoOpaque::new(buffer)), bytes);
        }
    }
}
