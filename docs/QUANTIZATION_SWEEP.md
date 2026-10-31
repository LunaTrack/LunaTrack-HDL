# Quantization sweep

`testdata/quantization_sweep.js` measures the MED + NEAR quantizer + Rice codec on exactly three `tdata_eye*.avi` videos. Run commands from the repository root with Node.js, FFmpeg, and FFprobe installed:

```sh
node testdata/quantization_sweep.js --mode sweep-max-bits --k 1 --near 3
node testdata/quantization_sweep.js --mode sweep-k --k-range 0:8:1 --max-bits 16 --near 3
node testdata/quantization_sweep.js --mode sweep-near --near-range 0:8:1 --max-bits 16 --k 1
node testdata/quantization_sweep.js --mode normal --k 1 --max-bits 16 --near 3
node testdata/quantization_sweep.js --mode normal --k 0 --max-bits 16 --near 3 --quantizer nu3357
```

`--quantizer` selects the quantizer. `uniform` (the default, so older runs
reproduce) uses the step `2*NEAR + 1`. `nu3357` is the active hardware
quantizer: residual magnitudes 0-1, 2-4 and 5-9 map to `abs(q)` 0, 1 and 2 with
offsets 0, 3 and 7, then each further 7 values add one to `abs(q)` and 7 to the
offset (`7*abs(q) - 8`). Its maximum error is 3, so it requires `--near 3`, and
its largest `abs(q)` is 38 (SQ_SIZE 7). The quantizer is recorded in
`report.json` (`codec.quantizer`), in `summary.csv` and in the reconstructed
image directory names.

`sweep-max-bits` tests caps 8–32 for a fixed K and NEAR. `sweep-k` and `sweep-near` test inclusive `START:END[:STEP]` ranges, or comma-separated values. `normal` runs one configuration and reports each video separately. The old single-letter mode names are rejected.

The input directory defaults to repository `testdata/`, and must contain exactly three matching AVI files. Output defaults to `testdata/quantization/<mode>/`. These defaults are rooted at the repository; explicit relative `--input-dir` and `--output-dir` values are resolved from the current working directory. Existing files with matching output names are overwritten while unrelated files remain, so use a new output directory to preserve a run or avoid stale reconstructed images. `--reconstruct` saves each reconstruction under `reconstructed/QUANTIZER_nearN_kN_bitsN/`.

The evaluator asks FFprobe for decoded-frame timestamps, then seeded sampling chooses 16 sorted zero-based frame indices with at least 0.5 seconds between selected timestamps. It does not require evenly spaced samples or include the first or last frame. Videos must have enough duration and timestamp density to supply 16 such frames; 16 frames separated by one second are sufficient, while a short dense clip can fail. Sampling has its own seeded random stream, separate from the noise stream, so a given `--seed` selects the same frames across modes and noise settings. A different seed can change the selection when multiple valid samples exist. FFmpeg scales each chosen frame while preserving aspect ratio until it covers 224×224, center-crops, and converts to 8-bit grayscale.

The accepted limits are K 0–8, NEAR 0–255, and cap 8–32, with `K < SQ_SIZE` and cap `>= SQ_SIZE`. Invalid combinations appear as invalid sweep rows when other configurations are valid. For example, NEAR=0 requires SQ_SIZE=9, making cap 8 invalid. An invalid fixed configuration in `normal` fails before extracting videos.

Optional noise is generated once per sampled clean frame before each codec sweep. For shot scale S>0 and grayscale pixel X, the shot component is `S × Poisson(X/S)`; S=0 leaves X unchanged. Read noise adds Gaussian noise with zero mean and the requested sigma. The result is clamped to 0–255 and rounded to 8-bit. For example:

```sh
node testdata/quantization_sweep.js --mode normal --k 1 --max-bits 16 --near 3 --shot-noise 2 --read-noise 1.5 --seed 42 --reconstruct
```

Primary error metrics compare reconstruction with the codec input, including noise when enabled. MAE is the average absolute pixel error in DN; max error is the largest absolute pixel error. Percentage fields divide the corresponding DN value by 255 and multiply by 100. With noise enabled, additional clean-source MAE and max-error fields compare reconstruction against the original cover-resized grayscale pixels before noise.

`report.json` includes per-frame records and metadata, including selected indices and timestamps, bit and error sums/maxima, input hashes, and image paths. `summary.csv` has aggregate rows per setting for sweep modes and one row per video for `normal`. The console table reports aggregate rates and escape/compression metrics; error metrics appear only for `sweep-near` and `normal`. `normal` also prints each video's sampled frame indices. Source PGM files are stored under `frames/`, with separate noisy input PGMs when noise is enabled.

Run the focused tests with:

```sh
node testdata/test_quantization_sweep.js
```

The tests also compare `testdata/codec_golden_vectors.json` with the model
(regenerate it with `node testdata/codec_golden_vectors.js --write` after a
reviewed codec change) and, when the three videos and FFmpeg are present, check
the reference rate of `nu3357` with K=0 on seed 1: 1.924 bpp (uniform NEAR=3
with K=1 gives 2.184 bpp on the same frames).

The tool has no built-in design point: pass `--near` and `--k` explicitly. The active RTL codec uses the constants in `logic/rtl/common.sv` (currently `nu3357`, NEAR=3, K=0); any other parameter combination are software studies and do not establish FPGA synthesizability, timing, or hardware image quality. The high-mean Poisson sampler uses the PTRS rejection method reflected in [NumPy's Poisson sampling implementation](https://github.com/numpy/numpy/blob/main/numpy/random/src/distributions/distributions.c).
