import 'package:hooks/hooks.dart';
import 'package:code_assets/code_assets.dart';
import 'package:native_toolchain_rust/native_toolchain_rust.dart';
import 'package:prebuilt_binaries_hook/prebuilt_binaries_hook.dart';

/// The code asset of the native library.
const _assetName = 'src/rust/frb_generated.dart';

/// Downloads the native library if the app opted in, else builds the Rust crate
/// for the target platform, and registers it as a code asset.
void main(List<String> args) async {
  await build(args, (input, output) async {
    final buildCodeAssets = input.config.buildCodeAssets;
    if (!buildCodeAssets) {
      return;
    }

    // The files are built by .github/workflows/prebuilt-binaries.yml.
    const prebuilt = PrebuiltBinaryBuilder(
      assetName: _assetName,
      url: 'https://github.com/FrankenApps/oxhttp/releases/download/v{version}/oxhttp-{target}.bin',
    );
    if (await prebuilt.tryRun(input: input, output: output)) {
      return;
    }

    final targetOs = input.config.code.targetOS;
    // Keep the flags in sync with .github/workflows/prebuilt-binaries.yml.
    final cargoEnvironmentVariables = {'RUSTFLAGS': '--cfg reqwest_unstable'};

    if (targetOs == OS.iOS) {
      cargoEnvironmentVariables['IPHONEOS_DEPLOYMENT_TARGET'] = '13.0';
      cargoEnvironmentVariables['RUSTFLAGS'] =
          '--cfg reqwest_unstable -C link-arg=-mios-version-min=13.0';
    } else if (targetOs == OS.macOS) {
      cargoEnvironmentVariables['MACOSX_DEPLOYMENT_TARGET'] = '10.15';
      cargoEnvironmentVariables['RUSTFLAGS'] =
          '--cfg reqwest_unstable -C link-arg=-mmacosx-version-min=10.15';
    } else if (targetOs == OS.linux) {
      // Note: Linux loads the shared object by name, but cargo does not set a
      // SONAME by default, which is why the workaround via the RUSTFLAGS is
      // needed: https://github.com/rust-lang/cargo/issues/5045
      cargoEnvironmentVariables['RUSTFLAGS'] =
          '--cfg reqwest_unstable -C link-arg=-Wl,-soname=liboxhttp.so';
    } else if (targetOs == OS.android) {
      // Shrinks the library. Supported since API 23, Flutter requires 24.
      cargoEnvironmentVariables['RUSTFLAGS'] =
          '--cfg reqwest_unstable -C link-arg=-Wl,--pack-dyn-relocs=android';
    }

    await RustBuilder(
      assetName: _assetName,
      buildMode: _userDefine(input, 'debug', defaultValue: false)
          ? BuildMode.debug
          : BuildMode.release,
      enableDefaultFeatures: false,
      features: [if (_userDefine(input, 'http3', defaultValue: true)) 'http3'],
      extraCargoEnvironmentVariables: cargoEnvironmentVariables,
    ).run(input: input, output: output);

    output.dependencies.addAll(_cargoFiles(input));
  });
}

/// The files besides the sources whose changes must rebuild the library.
///
/// [RustBuilder] only tracks the source files, so changed dependencies, build
/// profiles or toolchains would keep the previous library.
List<Uri> _cargoFiles(BuildInput input) => [
  for (final name in ['Cargo.toml', 'Cargo.lock', 'rust-toolchain.toml'])
    input.packageRoot.resolve('rust/$name'),
];

/// Reads the boolean `hooks.user_defines.oxhttp.<name>` from the app's pubspec.yaml.
bool _userDefine(BuildInput input, String name, {required bool defaultValue}) {
  final value = input.userDefines[name];
  return switch (value) {
    null => defaultValue,
    false || 'false' => false,
    true || 'true' => true,
    _ => throw FormatException(
      'hooks.user_defines.oxhttp.$name must be true or false, but was: $value',
    ),
  };
}
