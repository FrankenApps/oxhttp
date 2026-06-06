import 'package:hooks/hooks.dart';
import 'package:code_assets/code_assets.dart';
import 'package:native_toolchain_rust/native_toolchain_rust.dart';

void main(List<String> args) async {
  await build(args, (input, output) async {
    final buildCodeAssets = input.config.buildCodeAssets;
    if (!buildCodeAssets) {
      return;
    }

    final targetOs = input.config.code.targetOS;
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
          '--cfg reqwest_unstable -C link-arg=-Wl,-soname=librhttp_dart.so';
    }

    await RustBuilder(
      assetName: 'src/rust/frb_generated.dart',
      extraCargoEnvironmentVariables: cargoEnvironmentVariables,
    ).run(input: input, output: output);
  });
}
