// Legacy per-camera codec reference, retained for entropy-format fixtures.
// Active shared NEAR quantization uses export_pipeline_fixtures.py.
//
// It mirrors the RTL's exact integer behavior:
//   MED predictor -> arithmetic quantization (>> 2) -> Rice_VAR16
//   -> LSB-first four-bit bitpacker.
// Input files are binary 224x224 PGM (P5), one byte per pixel.

const fs = require("fs");
const path = require("path");

const WIDTH = 224;
const HEIGHT = 224;
const QUANT_STRENGTH = 2;
const SQ_SIZE = 8;
const K = 2;
const MAX_CODE_BITS = 16;
const Q_THRESH = MAX_CODE_BITS - SQ_SIZE;

function signed9(bits) {
  bits &= 0x1ff;
  return (bits & 0x100) ? bits - 0x200 : bits;
}

function readPgm(file) {
  const bytes = fs.readFileSync(file);
  let p = 0;
  function token() {
    while (p < bytes.length) {
      if (bytes[p] === 35) { // '#'
        while (p < bytes.length && bytes[p] !== 10) p++;
      } else if (bytes[p] <= 32) {
        p++;
      } else break;
    }
    const start = p;
    while (p < bytes.length && bytes[p] > 32 && bytes[p] !== 35) p++;
    return bytes.subarray(start, p).toString("ascii");
  }
  if (token() !== "P5") throw new Error(`${file}: expected binary PGM (P5)`);
  const width = Number(token());
  const height = Number(token());
  const maxval = Number(token());
  if (width !== WIDTH || height !== HEIGHT || maxval !== 255)
    throw new Error(`${file}: expected ${WIDTH}x${HEIGHT} 8-bit PGM`);
  // Consume only the header delimiter.  A binary PGM may legitimately start
  // with pixel byte 0x00..0x20, which must not be skipped as whitespace.
  if (p < bytes.length && bytes[p] <= 32) p++;
  const pixels = bytes.subarray(p, p + WIDTH * HEIGHT);
  if (pixels.length !== WIDTH * HEIGHT) throw new Error(`${file}: truncated pixel data`);
  return Uint8Array.from(pixels);
}

function medPredictor(x, y, X, A, B, C) {
  if (y === 0) return x === 0 ? 0x80 : A;
  if (x === 0) return B;
  const maxAB = Math.max(A, B);
  const minAB = Math.min(A, B);
  if (C >= maxAB) return minAB;
  if (C <= minAB) return maxAB;
  return (A + B - C) & 0xff;
}

function quantize(residual) {
  const magnitude = Math.abs(residual);
  const q = magnitude >> QUANT_STRENGTH;
  return (residual < 0 ? -q : q) & 0xff;
}

function riceEncode(qbits) {
  const qsigned = (qbits & 0x80) ? (qbits - 0x100) : qbits;
  const residualU = (((qbits & 0xff) << 1) & 0xff) ^ (qsigned < 0 ? 0xff : 0);
  const quotient = residualU >> K;
  const remainder = residualU & ((1 << K) - 1);
  if (quotient < Q_THRESH)
    return { d: (1 << K) | remainder, length: quotient + 1 + K };
  return { d: residualU, length: MAX_CODE_BITS };
}

function encodeFrame(pixels) {
  // This is the RTL line buffer: one reconstructed pixel per x coordinate.
  const line = new Uint8Array(WIDTH);
  let A = 0;
  let C = 0;
  const rice = [];
  const residuals = [];

  for (let y = 0; y < HEIGHT; y++) {
    for (let x = 0; x < WIDTH; x++) {
      const X = pixels[y * WIDTH + x];
      const B = line[x];
      const Xhat = medPredictor(x, y, X, A, B, C);
      const residual = signed9((X - Xhat) & 0x1ff);
      const residualQ = quantize(residual);

      // RTL reconstruction intentionally uses the original residual bits,
      // not residualQ: {residual[7:2], 2'b10}, assigned into u8.
      const residualRecon = ((((residual & 0x1ff) >> 2) & 0x3f) << 2) | 2;
      const recon = (residualRecon + Xhat) & 0xff;
      line[x] = recon;
      A = recon;
      C = B;

      const frameEnd = x === WIDTH - 1 && y === HEIGHT - 1;
      const code = riceEncode(residualQ);
      rice.push({ ...code, frame_end: frameEnd });
      residuals.push({ x, y, X, Xhat, residual, residual_q: residualQ, recon });
    }
  }

  // Match BITPACKER16_VAR16: append four-bit chunks, preserving the RTL's
  // chunk ordering, and pad only at frame end.
  let buffer = 0n;
  let count = 0;
  const packed = [];
  for (const word of rice) {
    for (let bit = 0; bit < word.length; bit += 4) {
      const n = Math.min(4, word.length - bit);
      const mask = (1n << BigInt(n)) - 1n;
      const chunk = (BigInt(word.d) >> BigInt(bit)) & mask;
      buffer = (buffer << BigInt(n)) | chunk;
      count += n;
      if (count >= 16) {
        packed.push({ data: Number(buffer & 0xffffn), frame_end: false });
        buffer >>= 16n;
        count -= 16;
      }
    }
    if (word.frame_end) {
      if (count !== 0) packed.push({ data: Number(buffer & 0xffffn), frame_end: true });
      else if (packed.length) packed[packed.length - 1].frame_end = true;
      buffer = 0n;
      count = 0;
    }
  }
  return { rice, residuals, packed };
}

function writeHex(file, pixels) {
  fs.writeFileSync(file, Array.from(pixels, p => p.toString(16).padStart(2, "0")).join("\n") + "\n");
}

function main(inputDir = process.argv[2] || path.join(__dirname, "../../../testdata/pgm")) {
  const files = fs.readdirSync(inputDir).filter(f => f.toLowerCase().endsWith(".pgm")).sort();
  if (!files.length) throw new Error(`No PGM files found in ${inputDir}`);

  for (const name of files) {
    const input = path.join(inputDir, name);
    const pixels = readPgm(input);
    const result = encodeFrame(pixels);
    const stem = path.basename(name, path.extname(name));
    writeHex(path.join(inputDir, `${stem}.hex`), pixels);
    fs.writeFileSync(path.join(inputDir, `${stem}.reference.json`), JSON.stringify({
      width: WIDTH, height: HEIGHT, sq_size: SQ_SIZE, k: K,
      max_code_bits: MAX_CODE_BITS,
      rice_lengths: Array.from(new Set(result.rice.map(w => w.length))).sort((a, b) => a - b),
      residuals: result.residuals,
      rice: result.rice,
      packed: result.packed
    }, null, 2));
    console.log(`${stem}: ${result.rice.length} Rice words, ${result.packed.length} packed words`);
  }
}

if (require.main === module) main();

module.exports = { readPgm, encodeFrame, riceEncode, medPredictor, quantize };
