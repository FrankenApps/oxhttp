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

Render the charts after updating the results in `generate_png.py` (requires matplotlib):

```shell
python3 generate_png.py
```

Results: median of 3 runs of a macOS release build on an Intel Core i5-1038NG7.

## 1 KB x 10000
- oxhttp: 4611 ms
- http: 7139 ms
- dio: 8549 ms

## 10 MB x 100
- oxhttp: 5222 ms
- http: 27329 ms
- dio: 25565 ms
