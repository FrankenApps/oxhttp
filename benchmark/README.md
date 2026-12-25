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

## Results

Last measured on 2026-12-25 at commit `2509ffe`, with http 1.6.0 and dio 5.11.1. The results are the median of 3 runs of a
macOS release build on an Intel Core i5-1038NG7, with every library in its own process and App Nap turned off.

| Benchmark    | oxhttp  | http     | dio      |
|--------------|--------:|---------:|---------:|
| 1 KB x 10000 | 3399 ms |  5542 ms |  6981 ms |
| 10 MB x 100  | 2220 ms | 24846 ms | 23918 ms |

### Raw numbers

All times in ms, in the order of the runs.

`2509ffe`, measured on 2026-12-25:

| Benchmark    | Library | Run 1 | Run 2 | Run 3 | Median |
|--------------|---------|------:|------:|------:|-------:|
| 1 KB x 10000 | oxhttp  |  3399 |  3169 |  3595 |   3399 |
| 1 KB x 10000 | http    |  5544 |  5542 |  5502 |   5542 |
| 1 KB x 10000 | dio     |  6892 |  6981 |  7017 |   6981 |
| 10 MB x 100  | oxhttp  |  2220 |  2137 |  2228 |   2220 |
| 10 MB x 100  | http    | 24821 | 24846 | 25028 |  24846 |
| 10 MB x 100  | dio     | 23528 | 24433 | 23918 |  23918 |

`1f177ee`, measured on 2026-12-22:

| Benchmark    | Library | Run 1 | Run 2 | Run 3 | Median |
|--------------|---------|------:|------:|------:|-------:|
| 1 KB x 10000 | oxhttp  |  3227 |  3154 |  3567 |   3227 |
| 1 KB x 10000 | http    |  5478 |  5456 |  5885 |   5478 |
| 1 KB x 10000 | dio     |  7019 |  6862 |  6986 |   6986 |
| 10 MB x 100  | oxhttp  |  2182 |  2115 |  2065 |   2115 |
| 10 MB x 100  | http    | 24620 | 25316 | 24532 |  24620 |
| 10 MB x 100  | dio     | 24585 | 23874 | 23817 |  23874 |

### Comparison of both commits

The times of different days are not directly comparable, so the oxhttp build of `1f177ee` was measured again on 2026-12-25,
alternating with the one of `2509ffe`:

| Benchmark    | Commit    | Run 1 | Run 2 | Run 3 | Median |
|--------------|-----------|------:|------:|------:|-------:|
| 1 KB x 10000 | `1f177ee` |  3606 |  3113 |  3212 |   3212 |
| 1 KB x 10000 | `2509ffe` |  3399 |  3169 |  3595 |   3399 |
| 10 MB x 100  | `1f177ee` |  2148 |  2233 |  2230 |   2230 |
| 10 MB x 100  | `2509ffe` |  2220 |  2137 |  2228 |   2220 |

Because the small downloads vary a lot between runs, they were followed by 10 more alternating pairs:

| Commit    | 1    | 2    | 3    | 4    | 5    | 6    | 7    | 8    | 9    | 10   | Median |
|-----------|-----:|-----:|-----:|-----:|-----:|-----:|-----:|-----:|-----:|-----:|-------:|
| `1f177ee` | 3009 | 2902 | 2795 | 2803 | 2792 | 2895 | 3383 | 3204 | 2939 | 2860 |   2899 |
| `2509ffe` | 3216 | 2995 | 2914 | 2989 | 2968 | 2995 | 3178 | 3078 | 3028 | 3075 |   3012 |

Large downloads are as fast as before. Small downloads take about 4 % longer, which is about 10 µs per request.
