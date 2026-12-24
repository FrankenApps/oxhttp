## Generate Dart code after modifying the Rust code

Install the `flutter_rust_bridge_codegen` package. Its version must match the
`flutter_rust_bridge` version pinned in `pubspec.yaml` and `rust/Cargo.toml`:

```shell
cargo install flutter_rust_bridge_codegen --version 2.13.0 --locked
```

Run the following command from the `oxhttp/` directory to generate the Dart code:

Unix:

```shell
RUSTFLAGS='--cfg reqwest_unstable' flutter_rust_bridge_codegen generate
```

Windows (Powershell):

```shell
$env:RUSTFLAGS='--cfg reqwest_unstable'; flutter_rust_bridge_codegen generate
```

Commit the generated files together with the Rust change.

## Update the public suffix list

Before a release, update the domains for which servers cannot set cookies (requires a Unix shell):

```shell
tool/update_public_suffixes.sh
```
