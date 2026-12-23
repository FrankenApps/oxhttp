These certificates and the unencrypted private key are **test-only** fixtures for
local WebSocket TLS and certificate pinning integration tests. The CA is valid until September 2036.
The server certificate expires on January 3, 2029 and must be regenerated before
then. Its 825-day lifetime meets the [Apple platform verifier requirements](https://support.apple.com/en-us/103769).
The CA is deliberately absent from platform and Mozilla trust stores. The server
certificate covers `localhost` and `127.0.0.1`, with server authentication usage.

To regenerate (OpenSSL 1.1.1 or later), run from this directory. Use the explicit
configuration so system OpenSSL defaults cannot introduce duplicate extensions:

```sh
openssl req -x509 -newkey rsa:2048 -nodes -keyout /tmp/rhttp-test-ca.key -out ca.pem -days 3650 -config openssl.cnf
openssl req -newkey rsa:2048 -nodes -keyout server.key -out /tmp/rhttp-test-server.csr -subj '/CN=localhost' -config openssl.cnf
openssl x509 -req -in /tmp/rhttp-test-server.csr -CA ca.pem -CAkey /tmp/rhttp-test-ca.key -set_serial 1 -out server.pem -days 825 -extfile openssl.cnf -extensions server_extensions
```

The CA private key is not needed by the tests and should not be committed.

Then update the hashes in `test/integration/certificate_pinning_test.dart`: the
fingerprint of `server.pem` and the public keys of `server.pem` and `ca.pem`.

```sh
openssl x509 -in server.pem -noout -fingerprint -sha256
openssl x509 -in server.pem -pubkey -noout | openssl pkey -pubin -outform der | openssl dgst -sha256 -binary | openssl base64
```
