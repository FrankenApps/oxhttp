# Releasing

`oxhttp` and `oxhttp_flutter` are always released together, with the same version. `<version>` below is that version,
e.g. `0.1.0`. Run all commands from the root of the repository.

A version on pub.dev cannot be replaced or deleted, only retracted. The order of the steps matters: the build hook of a
published `oxhttp` downloads the prebuilt libraries from the GitHub release with the same version.

## 1. Prepare the release

On a branch:

- [ ] **Public suffix list:** update it with `(cd oxhttp && dart run tool/update_public_suffixes.dart)`.
- [ ] **Rust dependencies:** update them with `(cd oxhttp/rust && cargo update)`, at least if a new version fixes a
  vulnerability. Check that the versions of hyper, h2 and h3 still match those of reqwest.
- [ ] **Flutter versions:** the current and the previous minor version are supported. After a new Flutter release, update
  them in `ci.yml`, both `pubspec.yaml` files and both READMEs.
- [ ] **Version:** set it in `oxhttp/pubspec.yaml` and `oxhttp_flutter/pubspec.yaml`, also if only one of the packages
  changed. Raise the dependency on `oxhttp` to `^<version>` in `oxhttp_flutter/pubspec.yaml` and
  `test/e2e/oxhttp_e2e/pubspec.yaml`, then run `flutter pub get`.
- [ ] **Changelogs:** rename `## Unreleased` to `## <version>` in both `CHANGELOG.md` files. Every change that users
  notice needs an entry. Breaking changes start with `**BREAKING**:` and need a new minor version before 1.0.0, a new
  major version afterwards.
- [ ] **READMEs:** check that both describe the new features. Large parts of them are identical.

## 2. Test

- [ ] CI passes on the pull request. If a macOS or iOS job was cancelled because GitHub had no runner, run its tests
  locally:

  ```shell
  (cd test/e2e/oxhttp_e2e && dart test)   # on macOS
  test/e2e/run_mobile.sh ios
  ```

- [ ] The [end-to-end tests](test/e2e/README.md) pass on a physical iPhone and, if possible, on a physical Android device.
- [ ] The trial runs report no errors and list only files that belong into the packages:

  ```shell
  (cd oxhttp && dart pub publish --dry-run)
  (cd oxhttp_flutter && flutter pub publish --dry-run)
  ```

  One warning is expected for `oxhttp`: its version of `flutter_rust_bridge` is pinned, because it must match the
  generated code.

Merge the pull request into `main`. Use this commit for all further steps. If something has to be changed after that,
start again with the tests.

## 3. Build the prebuilt libraries

- [ ] Start the workflow, and note the id of its run:

  ```shell
  gh workflow run prebuilt-binaries.yml --ref main
  gh run list --workflow prebuilt-binaries.yml --limit 1 --json databaseId,headSha
  ```

  `headSha` must be the commit that is released.
- [ ] The summary of the run lists no missing targets. Otherwise, run the jobs of these targets again
  on the page of the run. Their libraries are added to those that were already built.
- [ ] Download the files into a new directory outside of the repository and verify them:

  ```shell
  gh run download <run-id> --name prebuilt-binaries --dir ../prebuilt
  (cd ../prebuilt && shasum -a 256 --check checksums.txt)
  ```

  There must be 15 files: 12 libraries (`oxhttp-<target>.bin`), `checksums.txt`, `THIRD-PARTY-LICENSES.txt` and
  `THIRD-PARTY-LICENSES-RUST.html`.

## 4. Create the GitHub release

- [ ] Create the release with **all** files and without renaming them. The licenses require that both license files are
  published with the libraries. The tag must be `v<version>`, and `<commit>` the full hash of the released commit.

  ```shell
  gh release create v<version> ../prebuilt/* --target <commit> --title v<version> --notes "<release notes>"
  ```

  List the most important changes and link to both changelogs. If a target is missing, name it.
- [ ] Test the download before publishing: enable [prebuilt binaries](README.md#-prebuilt-binaries) with a checksum in an
  app that depends on the local packages by `path`, and send a request.

## 5. Publish the packages

From a clean checkout of the released commit:

- [ ] Publish `oxhttp` first, because `oxhttp_flutter` depends on it:

  ```shell
  (cd oxhttp && dart pub publish)
  ```

- [ ] Once `oxhttp` is available on pub.dev, publish `oxhttp_flutter`:

  ```shell
  (cd oxhttp_flutter && flutter pub publish)
  ```

## 6. Check the release

- [ ] A new Flutter app that depends on `oxhttp_flutter: ^<version>` from pub.dev can send a request, both with the
  library built from source and with the prebuilt one.
- [ ] The pages of [oxhttp](https://pub.dev/packages/oxhttp) and
  [oxhttp_flutter](https://pub.dev/packages/oxhttp_flutter) show the README, the changelog and the license correctly, and
  their links work.
