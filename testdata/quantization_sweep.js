// Scalar rate study of the active MED/NEAR codec.
'use strict';

const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const { spawnSync } = require('node:child_process');
const { parseArgs } = require('node:util');

const ROOT = path.resolve(__dirname, '..');
const WIDTH = 224;
const PIXELS = WIDTH * WIDTH;
const FRAME_COUNT = 16;
const MIN_FRAME_GAP_SECONDS = 0.5;
const HELP = `Usage: node testdata/quantization_sweep.js --mode MODE [options]
 sweep-max-bits: --k K --near NEAR                         (max-bits 8..32)
 sweep-k:        --k-range START:END[:STEP] --max-bits N --near NEAR
 sweep-near:     --near-range START:END[:STEP] --max-bits N --k K
 normal:         --k K --max-bits N --near NEAR             (per-dataset results)
Ranges are inclusive; comma-separated lists also work.
 --quantizer NAME     uniform (default, step 2*NEAR+1) or nu3357 (bins 0-1, 2-4, 5-9, then 7 wide; NEAR must be 3)
 --input-dir DIR      Directory with exactly three tdata_eye*.avi (default: testdata)
 --output-dir DIR     Reports and PGM frames (default: testdata/quantization/MODE)
 --shot-noise VALUE   Poisson scale in pixel units/event (0 or >=0.000001)
 --read-noise VALUE   Gaussian standard deviation in pixel units (default: 0)
 --seed N            Reproducible frame sampling and noise seed, uint32 (default: 1)
 --reconstruct       Save reconstructed 224x224 grayscale PGM images
 --ffmpeg PATH       FFmpeg executable (default: ffmpeg on PATH)
 --ffprobe PATH      FFprobe executable (default: ffprobe on PATH)
 --help              Show this help
K: 0..8, NEAR: 0..255, max-bits: 8..32. Requires K<SQ_SIZE and max-bits>=SQ_SIZE.
Invalid sweep combinations are reported without encoding. No parameters are inferred.
Each dataset supplies 16 random frames at least 0.5 seconds apart, resized with a center cover crop.
Errors compare reconstruction to the codec input; clean-source errors are also reported with noise.
Reports use unpadded Rice bit lengths; compression ratio = 8 / average bpp.
`;

function integer(value, name, min, max) {
    if (value === undefined || !/^\d+$/.test(value)) throw new Error(`${name} requires an integer`);
    const result = Number(value);
    if (!Number.isSafeInteger(result) || result < min || result > max)
        throw new Error(`${name} must be in ${min}..${max}`);
    return result;
}

function range(value, name, max) {
    if (value === undefined) throw new Error(`${name} is required`);
    if (value.includes(',')) return [...new Set(value.split(',').map(v => integer(v, name, 0, max)))];
    const parts = value.split(':');
    if (parts.length < 2 || parts.length > 3) throw new Error(`${name} expects START:END[:STEP] or a comma list`);
    const start = integer(parts[0], name, 0, max);
    const end = integer(parts[1], name, start, max);
    const step = integer(parts[2] ?? '1', `${name} step`, 1, max || 1);
    const values = [];
    for (let n = start; n <= end; n += step) values.push(n);
    return values;
}

function parseCli(argv) {
    const names = ['mode', 'k', 'near', 'max-bits', 'k-range', 'near-range', 'quantizer', 'input-dir',
        'output-dir', 'shot-noise', 'read-noise', 'seed', 'ffmpeg', 'ffprobe'];
    const options = Object.fromEntries(names.map(name => [name, { type: 'string' }]));
    options.reconstruct = { type: 'boolean' };
    options.help = { type: 'boolean' };
    const { values: v } = parseArgs({ args: argv, options });
    if (v.help) return { help: true };
    const mode = v.mode;
    if (!['sweep-max-bits', 'sweep-k', 'sweep-near', 'normal'].includes(mode))
        throw new Error('--mode must be sweep-max-bits, sweep-k, sweep-near or normal');
    const quantizer = v.quantizer ?? 'uniform';
    if (!Object.hasOwn(QUANTIZERS, quantizer))
        throw new Error(`--quantizer must be ${Object.keys(QUANTIZERS).join(' or ')}`);
    const allowed = {
        'sweep-max-bits': ['k', 'near'], 'sweep-k': ['k-range', 'max-bits', 'near'],
        'sweep-near': ['near-range', 'max-bits', 'k'], normal: ['k', 'max-bits', 'near'],
    }[mode];
    for (const key of ['k', 'near', 'max-bits', 'k-range', 'near-range'])
        if (v[key] !== undefined && !allowed.includes(key)) throw new Error(`--${key} is not used in mode ${mode}`);
    const noise = name => {
        const n = Number(v[name] ?? 0);
        if (!Number.isFinite(n) || n < 0 || v[name] === '') throw new Error(`--${name} must be finite and nonnegative`);
        return n;
    };
    const result = {
        mode,
        quantizer,
        k:mode === 'sweep-k' ? undefined : integer(v.k, '--k', 0, 8),
        near: mode === 'sweep-near' ? undefined : integer(v.near, '--near', 0, 255),
        maxBits: mode === 'sweep-max-bits' ? undefined : integer(v['max-bits'], '--max-bits', 8, 32),
        kRange: mode === 'sweep-k' ? range(v['k-range'], '--k-range', 8) : undefined,
        nearRange: mode === 'sweep-near' ? range(v['near-range'], '--near-range', 255) : undefined,
        inputDir: path.resolve(v['input-dir'] ?? path.join(ROOT, 'testdata')),
        outputDir: path.resolve(v['output-dir'] ?? path.join(__dirname, 'quantization', mode)),
        shotNoise: noise('shot-noise'), readNoise: noise('read-noise'),
        seed: integer(v.seed ?? '1', '--seed', 0, 0xffffffff),
        reconstruct: v.reconstruct ?? false,
        ffmpeg: v.ffmpeg ?? 'ffmpeg', ffprobe: v.ffprobe ?? 'ffprobe',
    };
    if (result.shotNoise > 0 && result.shotNoise < 1e-6)
        throw new Error('--shot-noise must be 0 or at least 0.000001');
    if (mode === 'normal') validateCodec(result);
    return result;
}

// Each quantizer maps the residual magnitude to |q| and |q| back to the
// reconstruction offset; the sign of q is the sign of the residual.
const QUANTIZERS = {
    uniform: {
        description: 'sign(X-P)*floor((abs(X-P)+NEAR)/(2*NEAR+1)); offset |q|*(2*NEAR+1)',
        maxQ: near => Math.floor((255 + near) / (2 * near + 1)),
        magnitude: (m, near) => Math.floor((m + near) / (2 * near + 1)),
        offset: (q, near) => q * (2 * near + 1),
    },
    // Fine bins near zero, where banding shows, then the uniform 7-wide step.
    nu3357: {
        description: '|q| 0, 1, 2 for |X-P| 0-1, 2-4, 5-9, then floor((|X-P|+11)/7); offset 0, 3, 7, then 7|q|-8',
        nearValues: [3],
        maxQ: () => 38,
        magnitude: m => m <= 1 ? 0 : m <= 4 ? 1 : m <= 9 ? 2 : Math.floor((m + 11) / 7),
        offset: q => q === 0 ? 0 : q === 1 ? 3 : q === 2 ? 7 : 7 * q - 8,
    },
};

function signedBits(near, quantizer = 'uniform') {
    return Math.ceil(Math.log2(QUANTIZERS[quantizer].maxQ(near) + 1)) + 1;
}

function validateCodec({ near, k, maxBits, quantizer = 'uniform' }) {
    integer(String(near), 'NEAR', 0, 255);
    integer(String(k), 'K', 0, 8);
    integer(String(maxBits), 'max-bits', 8, 32);
    const allowedNear = QUANTIZERS[quantizer].nearValues;
    if (allowedNear && !allowedNear.includes(near))
        throw new Error(`Quantizer ${quantizer} requires NEAR=${allowedNear.join(' or ')}`);
    const sqSize = signedBits(near, quantizer);
    if (k >= sqSize) throw new Error(`K=${k} must be below SQ_SIZE=${sqSize} for NEAR=${near}`);
    if (maxBits < sqSize) throw new Error(`max-bits=${maxBits} cannot hold the ${sqSize}-bit escape for NEAR=${near}`);
    return sqSize;
}

function reconstruct(predictor, q, near, quantizer = 'uniform') {
    const offset = QUANTIZERS[quantizer].offset(Math.abs(q), near);
    return Math.max(0, Math.min(255, predictor + (q < 0 ? -offset : offset)));
}

function quantize(x, predictor, near, quantizer = 'uniform') {
    const residual = x - predictor;
    const magnitude = QUANTIZERS[quantizer].magnitude(Math.abs(residual), near);
    const q = residual < 0 && magnitude !== 0 ? -magnitude : magnitude;
    return { q, reconstructed: reconstruct(predictor, q, near, quantizer) };
}

function riceCode(q, k, maxBits, sqSize) {
    const zigzag = q >= 0 ? 2 * q : -2 * q - 1;
    if (zigzag >= 2 ** sqSize) throw new Error('Residual does not fit SQ_SIZE');
    const quotient = Math.floor(zigzag / 2 ** k);
    if (quotient < maxBits - sqSize)
        return { data: 2 ** k + zigzag % 2 ** k, length: quotient + 1 + k, escape: false };
    return { data: zigzag, length: maxBits, escape: true };
}

function encodeFrame(pixels, { near, k, maxBits, quantizer = 'uniform' }, onCode) {
    const sqSize = validateCodec({ near, k, maxBits, quantizer });
    if (!(pixels instanceof Uint8Array) || pixels.length !== PIXELS)
        throw new Error(`Expected ${WIDTH}x${WIDTH} 8-bit pixels`);
    const reconstructed = new Uint8Array(PIXELS);
    const line = new Uint8Array(WIDTH);
    let a = 0, c = 0, totalBits = 0, escapes = 0, errorSum = 0, maxError = 0;
    for (let i = 0; i < PIXELS; i++) {
        const col = i % WIDTH;
        const b = line[col];
        let predictor;
        if (i < WIDTH) predictor = col === 0 ? 128 : a;
        else if (col === 0) predictor = b;
        else if (c >= Math.max(a, b)) predictor = Math.min(a, b);
        else if (c <= Math.min(a, b)) predictor = Math.max(a, b);
        else predictor = a + b - c;
        const result = quantize(pixels[i], predictor, near, quantizer);
        const code = riceCode(result.q, k, maxBits, sqSize);
        onCode?.(code);
        reconstructed[i] = line[col] = a = result.reconstructed;
        c = b;
        totalBits += code.length;
        escapes += Number(code.escape);
        const error = Math.abs(pixels[i] - a);
        errorSum += error;
        maxError = Math.max(maxError, error);
    }
    return { totalBits, escapes, bpp: totalBits / PIXELS, errorSum, maxError, reconstructed };
}

function random(seed) {
    let state = seed >>> 0;
    return () => {
        state = (state + 0x6d2b79f5) >>> 0;
        let t = Math.imul(state ^ (state >>> 15), state | 1);
        t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
        return (((t ^ (t >>> 14)) >>> 0) + 0.5) / 4294967296;
    };
}

const LOG_FACTORIAL = [0];
for (let i = 1; i < 256; i++) LOG_FACTORIAL[i] = LOG_FACTORIAL[i - 1] + Math.log(i);
function logFactorial(n) {
    if (n < LOG_FACTORIAL.length) return LOG_FACTORIAL[n];
    return (n + 0.5) * Math.log(n) - n + 0.5 * Math.log(2 * Math.PI) +
        1 / (12 * n) - 1 / (360 * n ** 3);
}

function poisson(lambda, rng) {
    if (!Number.isFinite(lambda) || lambda < 0) throw new Error('Poisson mean must be finite and nonnegative');
    if (lambda === 0) return 0;
    if (lambda < 30) {
        const limit = Math.exp(-lambda);
        let product = 1, n = -1;
        do { product *= rng(); n++; } while (product > limit);
        return n;
    }
    // Hoermann PTRS rejection avoids both a Gaussian substitute and O(lambda) sampling.
    const b = 0.931 + 2.53 * Math.sqrt(lambda);
    const a = -0.059 + 0.02483 * b;
    const invAlpha = 1.1239 + 1.1328 / (b - 3.4);
    const vr = 0.9277 - 3.6224 / (b - 2);
    for (;;) {
        const u = rng() - 0.5, v = rng(), us = 0.5 - Math.abs(u);
        const n = Math.floor((2 * a / us + b) * u + lambda + 0.43);
        if (n < 0 || us === 0) continue;
        if (us >= 0.07 && v <= vr) return n;
        if (us < 0.013 && v > us) continue;
        if (Math.log(v) + Math.log(invAlpha) - Math.log(a / (us * us) + b) <=
            -lambda + n * Math.log(lambda) - logFactorial(n)) return n;
    }
}

function addNoise(pixels, shotNoise, readNoise, rng) {
    if (!Number.isFinite(shotNoise) || shotNoise < 0 || (shotNoise > 0 && shotNoise < 1e-6) ||
        !Number.isFinite(readNoise) || readNoise < 0) throw new Error('Invalid noise strength');
    const output = new Uint8Array(pixels.length);
    for (let i = 0; i < pixels.length; i++) {
        const shot = shotNoise === 0 ? pixels[i] : shotNoise * poisson(pixels[i] / shotNoise, rng);
        const gaussian = readNoise === 0 ? 0 :
            readNoise * Math.sqrt(-2 * Math.log(rng())) * Math.cos(2 * Math.PI * rng());
        output[i] = Math.round(Math.max(0, Math.min(255, shot + gaussian)));
    }
    return output;
}

function selectFrames(timestamps, rng = random(1)) {
    if (!Array.isArray(timestamps) || timestamps.some((t, i) =>
        !Number.isFinite(t) || (i > 0 && t < timestamps[i - 1])))
        throw new Error('Frame timestamps must be finite and nondecreasing');
    const next = new Uint32Array(timestamps.length);
    for (let i = 0, j = 0; i < timestamps.length; i++) {
        j = Math.max(j, i + 1);
        while (j < timestamps.length && timestamps[j] - timestamps[i] < MIN_FRAME_GAP_SECONDS) j++;
        next[i] = j;
    }
    // Weight each choice by its valid completions, avoiding late-frame bias and dead ends.
    const ways = Array.from({ length: FRAME_COUNT + 1 }, () => new Float64Array(timestamps.length + 1));
    ways[0].fill(1);
    for (let remaining = 1; remaining <= FRAME_COUNT; remaining++)
        for (let i = timestamps.length - 1; i >= 0; i--)
            ways[remaining][i] = ways[remaining][i + 1] + ways[remaining - 1][next[i]];
    if (ways[FRAME_COUNT][0] === 0)
        throw new Error(`Dataset cannot supply ${FRAME_COUNT} frames at least ${MIN_FRAME_GAP_SECONDS} seconds apart`);
    const indices = [];
    let remaining = FRAME_COUNT;
    for (let i = 0; remaining > 0;) {
        if (rng() * ways[remaining][i] < ways[remaining - 1][next[i]]) {
            indices.push(i);
            i = next[i];
            remaining--;
        } else i++;
    }
    return indices;
}

function runTool(executable, args, maxBuffer = 32 * 1024 * 1024) {
    const result = spawnSync(executable, args, { maxBuffer, windowsHide: true });
    if (result.error) throw new Error(`${executable}: ${result.error.message}`);
    if (result.status !== 0) throw new Error(`${executable} failed: ${result.stderr.toString().trim()}`);
    return result.stdout;
}

function writePgm(file, pixels) {
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, Buffer.concat([Buffer.from(`P5\n${WIDTH} ${WIDTH}\n255\n`), Buffer.from(pixels)]));
}

function digest(bytes) { return crypto.createHash('sha256').update(bytes).digest('hex'); }
function relative(base, file) { return path.relative(base, file).split(path.sep).join('/'); }

function extractDatasets(options) {
    const names = fs.readdirSync(options.inputDir).filter(name => /^tdata_eye.*\.avi$/i.test(name)).sort();
    if (names.length !== 3) throw new Error(`Expected exactly 3 tdata_eye*.avi datasets; found ${names.length}`);
    const samplingRng = random(options.seed);
    const noiseRng = random(options.seed ^ 0xa5a5a5a5);
    return names.map((name, datasetIndex) => {
        const file = path.join(options.inputDir, name);
        const probe = JSON.parse(runTool(options.ffprobe, ['-v', 'error', '-select_streams', 'v:0',
            '-show_entries', 'stream=width,height,avg_frame_rate:frame=best_effort_timestamp_time', '-of', 'json', file]));
        if (!probe.streams?.length || !probe.frames?.length) throw new Error(`${name}: no decoded video frames`);
        const timestamps = probe.frames.map(frame => Number(frame.best_effort_timestamp_time));
        const indices = selectFrames(timestamps, samplingRng);
        const selection = indices.map(n => `eq(n\\,${n})`).join('+');
        const filter = `select='${selection}',scale=${WIDTH}:${WIDTH}:force_original_aspect_ratio=increase:flags=lanczos,` +
            `crop=${WIDTH}:${WIDTH},format=gray,setsar=1`;
        const raw = runTool(options.ffmpeg, ['-v', 'error', '-i', file, '-map', '0:v:0', '-an', '-vf', filter,
            '-vsync', '0', '-frames:v', String(FRAME_COUNT), '-pix_fmt', 'gray', '-f', 'rawvideo', 'pipe:1']);
        if (raw.length !== FRAME_COUNT * PIXELS) throw new Error(`${name}: expected 16 grayscale frames, got ${raw.length} bytes`);
        const frames = indices.map((frameIndex, i) => {
            const clean = raw.subarray(i * PIXELS, (i + 1) * PIXELS);
            const pixels = addNoise(clean, options.shotNoise, options.readNoise, noiseRng);
            const stem = `dataset${datasetIndex}_frame${String(frameIndex).padStart(6, '0')}`;
            const sourceFile = path.join(options.outputDir, 'frames', `${stem}_source.pgm`);
            const inputFile = options.shotNoise || options.readNoise ?
                path.join(options.outputDir, 'frames', `${stem}_input.pgm`) : sourceFile;
            writePgm(sourceFile, clean);
            if (inputFile !== sourceFile) writePgm(inputFile, pixels);
            return { frameIndex, timestampSeconds: timestamps[frameIndex],
                sourceImage: relative(options.outputDir, sourceFile), inputImage: relative(options.outputDir, inputFile),
                inputSha256: digest(pixels), pixels, cleanPixels: clean, stem };
        });
        console.error(`${name}: frames ${indices.join(', ')} (${probe.frames.length} decoded frames)`);
        return { datasetIndex, name, source: relative(ROOT, file), sourceSha256: digest(fs.readFileSync(file)),
            ...probe.streams[0], totalFrames: probe.frames.length, frames };
    });
}

function summarize(results) {
    const bpps = results.map(r => r.bpp).sort((a, b) => a - b);
    const totalBits = results.reduce((sum, r) => sum + r.totalBits, 0);
    const totalEscapes = results.reduce((sum, r) => sum + r.escapes, 0);
    const pixels = results.length * PIXELS;
    const mae = results.reduce((sum, r) => sum + r.errorSum, 0) / pixels;
    const maxError = Math.max(...results.map(r => r.maxError));
    const summary = { frames: results.length, totalBits, totalEscapes, averageBpp: totalBits / pixels,
        medianBpp: (bpps[Math.floor((bpps.length - 1) / 2)] + bpps[Math.floor(bpps.length / 2)]) / 2,
        escapeRatio: totalEscapes / pixels, compressionRatio: 8 * pixels / totalBits,
        averageAbsoluteError: mae, maxAbsoluteError: maxError,
        averageErrorPercent: 100 * mae / 255, maxErrorPercent: 100 * maxError / 255 };
    if (results[0].cleanErrorSum !== undefined) {
        summary.cleanAverageAbsoluteError = results.reduce((sum, r) => sum + r.cleanErrorSum, 0) / pixels;
        summary.cleanMaxAbsoluteError = Math.max(...results.map(r => r.cleanMaxError));
        summary.cleanAverageErrorPercent = 100 * summary.cleanAverageAbsoluteError / 255;
        summary.cleanMaxErrorPercent = 100 * summary.cleanMaxAbsoluteError / 255;
    }
    return summary;
}

function main(argv = process.argv.slice(2)) {
    const options = parseCli(argv);
    if (options.help) { console.log(HELP); return; }
    const configurations = options.mode === 'sweep-max-bits' ? Array.from({ length: 25 }, (_, i) => ({ ...options, maxBits: i + 8 })) :
        options.mode === 'sweep-k' ? options.kRange.map(k => ({ ...options, k })) :
        options.mode === 'sweep-near' ? options.nearRange.map(near => ({ ...options, near })) : [options];
    if (!configurations.some(config => {
        try { validateCodec(config); return true; } catch { return false; }
    })) throw new Error('No valid configurations: check K, NEAR and max-bits/SQ_SIZE');
    const datasets = extractDatasets(options);
    const rows = [], frameResults = [];
    for (const config of configurations) {
        const settings = { quantizer: config.quantizer, k: config.k, near: config.near, maxBits: config.maxBits,
            sqSize: signedBits(config.near, config.quantizer) };
        try { validateCodec(config); } catch (error) {
            rows.push({ ...settings, valid: false, reason: error.message });
            continue;
        }
        const results = [];
        for (const dataset of datasets) {
            const datasetResults = [];
            for (const frame of dataset.frames) {
                const result = encodeFrame(frame.pixels, config);
                let reconstructedImage;
                if (options.reconstruct) {
                    const output = path.join(options.outputDir, 'reconstructed',
                        `${config.quantizer}_near${config.near}_k${config.k}_bits${config.maxBits}`, `${frame.stem}.pgm`);
                    writePgm(output, result.reconstructed);
                    reconstructedImage = relative(options.outputDir, output);
                }
                const { reconstructed, ...metrics } = result;
                if (options.shotNoise || options.readNoise) {
                    metrics.cleanErrorSum = 0;
                    metrics.cleanMaxError = 0;
                    for (let i = 0; i < PIXELS; i++) {
                        const error = Math.abs(frame.cleanPixels[i] - reconstructed[i]);
                        metrics.cleanErrorSum += error;
                        metrics.cleanMaxError = Math.max(metrics.cleanMaxError, error);
                    }
                }
                const row = { datasetIndex: dataset.datasetIndex, frameIndex: frame.frameIndex,
                    ...settings, ...metrics, reconstructedImage };
                datasetResults.push(row);
                results.push(row);
                frameResults.push(row);
            }
            if (options.mode === 'normal') rows.push({ datasetIndex: dataset.datasetIndex, dataset: dataset.name,
                frameIndices: dataset.frames.map(f => f.frameIndex), ...settings, valid: true, ...summarize(datasetResults) });
        }
        if (options.mode !== 'normal') rows.push({ ...settings, valid: true, ...summarize(results) });
    }
    const report = {
        mode: options.mode, width: WIDTH, height: WIDTH, framesPerDataset: FRAME_COUNT,
        sampling: { method: 'seeded random selection using decoded timestamps', seed: options.seed,
            minimumGapSeconds: MIN_FRAME_GAP_SECONDS },
        noise: { shotScale: options.shotNoise, readSigma: options.readNoise, seed: options.seed,
            model: 'round(clamp(shotScale*Poisson(X/shotScale) + Normal(0, readSigma^2), 0, 255))',
            disabledShot: 'use X', errorReference: 'codec input after optional noise',
            cleanErrorReference: 'original grayscale cover-resized source before noise' },
        metrics: { bpp: 'Rice codeword bits / pixels; excludes padding and transport',
            medianBpp: 'median of per-frame bpp', escapeRatio: 'escaped pixels / total pixels',
            compressionRatio: '8 / averageBpp', errorPercent: 'absolute error / 255 * 100' },
        codec: { quantizer: options.quantizer, quantization: QUANTIZERS[options.quantizer].description,
            reconstruction: 'clamp(P+sign(q)*offset(|q|),0,255)', riceThreshold: 'maxBits-SQ_SIZE',
            note: 'Parameter study, not hardware qualification; active RTL constants are defined in logic/rtl/common.sv.',
            sources: ['logic/rtl/common.sv', 'logic/rtl/spatial_dpcm.sv', 'logic/rtl/rice.sv'].map(name =>
                ({ file: name, sha256: digest(fs.readFileSync(path.join(ROOT, name))) })) },
        preprocessing: '16 random zero-based decoded frame indices at least 0.5 seconds apart; Lanczos cover resize, center crop, 8-bit grayscale',
        datasets: datasets.map(dataset => ({ ...dataset,
            frames: dataset.frames.map(({ pixels, cleanPixels, stem, ...metadata }) => metadata) })),
        rows, frameResults,
    };
    fs.writeFileSync(path.join(options.outputDir, 'report.json'), JSON.stringify(report, null, 2) + '\n');
    const columns = ['datasetIndex', 'dataset', 'frameIndices', 'quantizer', 'k', 'near', 'maxBits', 'sqSize', 'valid',
        'averageBpp', 'medianBpp', 'escapeRatio', 'compressionRatio', 'averageAbsoluteError', 'maxAbsoluteError',
        'averageErrorPercent', 'maxErrorPercent', 'cleanAverageAbsoluteError', 'cleanMaxAbsoluteError',
        'cleanAverageErrorPercent', 'cleanMaxErrorPercent', 'reason'];
    const csv = value => `"${String(value ?? '').replaceAll('"', '""')}"`;
    fs.writeFileSync(path.join(options.outputDir, 'summary.csv'), [columns.join(','), ...rows.map(row =>
        columns.map(key => csv(Array.isArray(row[key]) ? row[key].join(';') : row[key])).join(','))].join('\n') + '\n');
    console.table(rows.map(row => row.valid ? {
        ...(options.mode === 'normal' ? { dataset: row.datasetIndex, frames: row.frameIndices.join(' ') } : {}),
        K: row.k, NEAR: row.near, bits: row.maxBits,
        mean_bpp: row.averageBpp.toFixed(5), median_bpp: row.medianBpp.toFixed(5),
        escape_pct: (100 * row.escapeRatio).toFixed(3), compression: row.compressionRatio.toFixed(3),
        ...(options.mode === 'sweep-near' || options.mode === 'normal' ? {
            mean_error: row.averageAbsoluteError.toFixed(4), max_error: row.maxAbsoluteError,
            mean_error_pct: row.averageErrorPercent.toFixed(4), max_error_pct: row.maxErrorPercent.toFixed(4),
            ...(row.cleanAverageAbsoluteError === undefined ? {} : {
                clean_mean_error: row.cleanAverageAbsoluteError.toFixed(4), clean_max_error: row.cleanMaxAbsoluteError,
            }),
        } : {}),
    } : { K: row.k, NEAR: row.near, bits: row.maxBits, invalid: row.reason }));
    console.error(`Wrote ${path.join(options.outputDir, 'report.json')} and summary.csv`);
    return report;
}

if (require.main === module) {
    try { main(); } catch (error) { console.error(error.message); process.exitCode = 1; }
}
module.exports = { QUANTIZERS, quantize, reconstruct, signedBits, riceCode, encodeFrame, random, poisson, addNoise, selectFrames, parseCli, summarize, main };
