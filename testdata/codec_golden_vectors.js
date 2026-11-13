// Golden vectors for the active codec (nu3357 quantizer, K=0), checked by the
// JS tests here and by the PC codec crate.
'use strict';

const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const { QUANTIZERS, quantize, riceCode, signedBits, encodeFrame } = require('./quantization_sweep.js');

const WIDTH = 224;
const PIXELS = WIDTH * WIDTH;
const CODEC = { quantizer: 'nu3357', near: 3, k: 0, maxBits: 16 };
const VECTOR_FILE = path.join(__dirname, 'codec_golden_vectors.json');

// Numerical Recipes LCG; each frame draws the top byte after every update.
function lcg(seed) {
    let state = seed >>> 0;
    return () => {
        state = (Math.imul(state, 1664525) + 1013904223) >>> 0;
        return state >>> 24;
    };
}

// Wrapping ramp with small noise: mostly short codes, plus escapes at the wraps.
function rampFrame() {
    const next = lcg(1);
    const pixels = new Uint8Array(PIXELS);
    for (let i = 0; i < PIXELS; i++) pixels[i] = (i % WIDTH + 2 * Math.floor(i / WIDTH) + (next() >> 5)) & 0xff;
    return pixels;
}

// Uniform noise: every bin, both clamps and many escapes.
function noiseFrame() {
    const next = lcg(2);
    return Uint8Array.from({ length: PIXELS }, () => next());
}

const FRAMES = [
    { name: 'ramp', generator: '(x + 2*y + (lcg(1) >> 5)) & 255 in raster order', pixels: rampFrame() },
    { name: 'noise', generator: 'lcg(2) in raster order', pixels: noiseFrame() },
];

// MSB-first bit string packed into 16-bit halfwords stored little-endian,
// the stream layout of the AHB words and the PC decoder. Each frame ends with
// the delimiter words 0x0000 0x0001, or 0x0000 0x0000 0x0001 when the FPGA saw a
// sensor line of the wrong length; the last partial halfword is zero padded.
class StreamWriter {
    constructor() { this.bits = []; }
    put(data, length) {
        for (let bit = length - 1; bit >= 0; bit--) this.bits.push(Math.floor(data / 2 ** bit) % 2);
    }
    bytes() {
        const padded = [...this.bits, ...new Array((16 - this.bits.length % 16) % 16).fill(0)];
        const out = Buffer.alloc(padded.length / 8);
        for (let h = 0; h < padded.length / 16; h++) {
            let half = 0;
            for (let b = 0; b < 16; b++) half = half * 2 + padded[h * 16 + b];
            out.writeUInt16LE(half, 2 * h);
        }
        return out;
    }
}

function sha256(bytes) { return crypto.createHash('sha256').update(bytes).digest('hex'); }

function build() {
    const quantizer = QUANTIZERS[CODEC.quantizer];
    const sqSize = signedBits(CODEC.near, CODEC.quantizer);
    const maxQ = quantizer.maxQ(CODEC.near);
    const codewords = [];
    for (let q = -maxQ; q <= maxQ; q++) {
        const code = riceCode(q, CODEC.k, CODEC.maxBits, sqSize);
        codewords.push({ q, bits: code.data.toString(2).padStart(code.length, '0'), escape: code.escape });
    }
    const stream = new StreamWriter();
    const frames = FRAMES.map(frame => {
        const result = encodeFrame(frame.pixels, CODEC, code => stream.put(code.data, code.length));
        stream.put(0x0000, 16);
        stream.put(0x0001, 16);
        return { name: frame.name, generator: frame.generator, inputSha256: sha256(frame.pixels),
            totalBits: result.totalBits, escapes: result.escapes, maxError: result.maxError,
            reconstructionSha256: sha256(result.reconstructed) };
    });
    const bytes = stream.bytes();
    // The same two frames, the first one flagged bad: a decoder drops it and
    // still recovers the second one.
    const badStream = new StreamWriter();
    FRAMES.forEach((frame, index) => {
        encodeFrame(frame.pixels, CODEC, code => badStream.put(code.data, code.length));
        badStream.put(0x0000, 16);
        if (index === 0) badStream.put(0x0000, 16);
        badStream.put(0x0001, 16);
    });
    const badBytes = badStream.bytes();
    return {
        description: 'Golden vectors of the active codec. Regenerate with node testdata/codec_golden_vectors.js --write.',
        codec: { ...CODEC, sqSize, maxQ, quantization: quantizer.description,
            reconstruction: 'clamp(P+sign(q)*offset(|q|),0,255)' },
        lcg: 'state = state*1664525 + 1013904223 mod 2^32, then take state >> 24; state starts at the seed',
        magnitudeByResidual: Array.from({ length: 256 }, (_, m) => quantizer.magnitude(m, CODEC.near)),
        offsetByMagnitude: Array.from({ length: maxQ + 1 }, (_, q) => quantizer.offset(q, CODEC.near)),
        codewords,
        frames,
        stream: { frames: FRAMES.map(frame => frame.name), bits: stream.bits.length, bytes: bytes.length,
            first32Hex: bytes.subarray(0, 32).toString('hex'), sha256: sha256(bytes),
            completeHalfwordsSha256: sha256(bytes.subarray(0, 2 * Math.floor(stream.bits.length / 16))) },
        badFrameStream: { frames: FRAMES.map(frame => frame.name), badFrames: [FRAMES[0].name],
            delimiter: '0x0000 0x0001', badDelimiter: '0x0000 0x0000 0x0001',
            bits: badStream.bits.length, bytes: badBytes.length, sha256: sha256(badBytes),
            completeHalfwordsSha256: sha256(badBytes.subarray(0, 2 * Math.floor(badStream.bits.length / 16))) },
        samples: [[0, 0], [1, 0], [0, 2], [128, 124], [140, 128], [100, 109], [255, 0], [0, 255], [3, 0], [252, 255]]
            .map(([x, p]) => ({ x, p, ...quantize(x, p, CODEC.near, CODEC.quantizer) })),
    };
}

function main(argv = process.argv.slice(2)) {
    const text = JSON.stringify(build(), null, 2) + '\n';
    if (argv.includes('--write')) {
        fs.writeFileSync(VECTOR_FILE, text);
        console.log(`Wrote ${path.relative(process.cwd(), VECTOR_FILE)}`);
    } else if (fs.readFileSync(VECTOR_FILE, 'utf8') !== text) {
        throw new Error('codec_golden_vectors.json is stale; rerun with --write after reviewing the codec change');
    } else {
        console.log('PASS codec golden vectors match the sweep model');
    }
}

if (require.main === module) {
    try { main(); } catch (error) { console.error(error.message); process.exitCode = 1; }
}
module.exports = { CODEC, lcg, rampFrame, noiseFrame, build };
