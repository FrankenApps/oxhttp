# benchmark

Start server:

```shell
cd nodejs
node server.js
```

Start benchmark:

```shell
cd benchmark
flutter run --release
```

macOS throttles the app after a while in the background (App Nap), which slows down the Dart clients in particular.
To avoid that, start the built app with App Nap turned off:

```shell
build/macos/Build/Products/Release/benchmark.app/Contents/MacOS/benchmark -NSAppSleepDisabled YES
```

Render the charts after updating the results in `generate_png.py` (requires matplotlib):

```shell
python3 generate_png.py
```

Results: median of 3 runs of a macOS release build on an Intel Core i5-1038NG7.

## 1 KB x 10000
- oxhttp: 3227 ms
- http: 5478 ms
- dio: 6986 ms

## 10 MB x 100
- oxhttp: 2115 ms
- http: 24620 ms
- dio: 23874 ms
