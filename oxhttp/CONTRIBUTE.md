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

Before a release, update the domains for which servers cannot set cookies:

```shell
dart run tool/update_public_suffixes.dart
```

## Build prebuilt binaries

The workflow [Prebuilt binaries](../.github/workflows/prebuilt-binaries.yml) builds the native library for all supported
targets in the format of [prebuilt_binaries_hook](https://pub.dev/packages/prebuilt_binaries_hook). Start it on GitHub
under "Actions", or with the GitHub CLI:

```shell
gh workflow run prebuilt-binaries.yml --ref main
```

Download the libraries (`oxhttp-<target>.bin`) and their SHA-256 checksums (`checksums.txt`) once it is done:

```shell
gh run download <run-id> --name prebuilt-binaries
```

If a target could not be built, e.g. because no macOS runner was available, the others are uploaded nevertheless and the
summary of the run lists what is missing. Re-run the job of the missing target to add it to the artifacts of the run.

To publish them, create a GitHub release with the tag `v<version>`, where `<version>` is that of `oxhttp/pubspec.yaml`,
and upload the content of `prebuilt-binaries` without renaming the files. The build hook of that version downloads from
there. Build the binaries from the same commit that is published.

The licenses of the software in the libraries require that `THIRD-PARTY-LICENSES.txt` and
`THIRD-PARTY-LICENSES-RUST.html` are published with them. The workflow creates both files with
[cargo-about](https://github.com/EmbarkStudios/cargo-about) and fails if a dependency has a license that
[about.toml](../.github/licenses/about.toml) does not accept, or no copyright holder.
