// Measure the exact FPGA DPCM + Rice bit count for several maximum Rice
// codeword widths.  This is a rate study only; it does not alter the RTL.
// The model intentionally follows codec_reference.js and rice.sv.
const fs = require('fs');
const path = require('path');

const WIDTH = 224;
const HEIGHT = 224;
const PIXELS = WIDTH * HEIGHT;
const QUANT_STRENGTH = 2;
const SQ_SIZE = 8;
const K = 2;

function signed9(bits) {
  bits &= 0x1ff;
  return (bits & 0x100) ? bits - 0x200 : bits;
}

function readPgm(file) {
  const bytes = fs.readFileSync(file);
  let p = 0;
  function token() {
    while (p < bytes.length) {
      if (bytes[p] === 35) {
        while (p < bytes.length && bytes[p] !== 10) p++;
      } else if (bytes[p] <= 32) p++;
      else break;
    }
    const start = p;
    while (p < bytes.length && bytes[p] > 32 && bytes[p] !== 35) p++;
    return bytes.subarray(start, p).toString('ascii');
  }
  if (token() !== 'P5') throw new Error(`${file}: expected binary PGM (P5)`);
  const width = Number(token());
  const height = Number(token());
  const maxval = Number(token());
  if (width !== WIDTH || height !== HEIGHT || maxval !== 255)
    throw new Error(`${file}: expected ${WIDTH}x${HEIGHT} 8-bit PGM`);
  // Consume the header delimiter only.  Pixel byte 0x00..0x20 is valid PGM
  // data and must not be mistaken for additional whitespace.
  if (p < bytes.length && bytes[p] <= 32) p++;
  const pixels = bytes.subarray(p, p + PIXELS);
  if (pixels.length !== PIXELS) throw new Error(`${file}: truncated pixel data`);
  return Uint8Array.from(pixels);
}

function medPredictor(x, y, A, B, C) {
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

function riceEncode(qbits, maxBits) {
  const qSigned = (qbits & 0x80) ? qbits - 0x100 : qbits;
  // This is the width-limited equivalent of the RTL expression:
  // (residual.data << 1) ^ sign-extension(residual.data[7]).
  const residualU = ((((qbits & 0xff) << 1) & 0xff) ^ (qSigned < 0 ? 0xff : 0)) & 0xff;
  const quotient = residualU >> K;
  const remainder = residualU & ((1 << K) - 1);
  const threshold = maxBits - SQ_SIZE;
  if (quotient < threshold) {
    return { d: (1 << K) | remainder, length: quotient + 1 + K, escape: false, quotient };
  }
  // The escape code is the raw zig-zag residual.  Its length is the selected
  // cap; because normal lengths stop below the cap, the length itself marks
  // the escape to a decoder.
  return { d: residualU, length: maxBits, escape: true, quotient };
}

function encodeLengths(pixels, maxBits) {
  if (!Number.isInteger(maxBits) || maxBits < SQ_SIZE || maxBits > 32)
    throw new Error(`maxBits must be an integer in [${SQ_SIZE},32]`);
  const line = new Uint8Array(WIDTH);
  let A = 0;
  let C = 0;
  let totalBits = 0;
  let escapes = 0;
  let maxQuotient = 0;
  const histogram = new Map();
  const words = [];

  for (let y = 0; y < HEIGHT; y++) {
    for (let x = 0; x < WIDTH; x++) {
      const X = pixels[y * WIDTH + x];
      const B = line[x];
      const Xhat = medPredictor(x, y, A, B, C);
      const residual = signed9((X - Xhat) & 0x1ff);
      const residualQ = quantize(residual);

      // Match SPATIAL_MED_DPCM_NEAR's rounded reconstruction.  This affects
      // future predictors, so it must remain in the rate model even though
      // only the Rice lengths are being measured.  The RTL writes the low
      // eight bits directly (the clipping helper is not used by this module).
      const residualRecon = ((((residual & 0x1ff) >> 2) & 0x3f) << 2) | 2;
      const recon = (residualRecon + Xhat) & 0xff;
      line[x] = recon;
      A = recon;
      C = B;

      const code = riceEncode(residualQ, maxBits);
      totalBits += code.length;
      if (code.escape) escapes++;
      if (code.quotient > maxQuotient) maxQuotient = code.quotient;
      histogram.set(code.length, (histogram.get(code.length) || 0) + 1);
      words.push(code);
    }
  }

  return {
    pixels: PIXELS,
    totalBits,
    packedWords: Math.ceil(totalBits / 16),
    padBits: Math.ceil(totalBits / 16) * 16 - totalBits,
    bitsPerPixel: totalBits / PIXELS,
    unpaddedBytesPerFrame: Math.ceil(totalBits / 8),
    // BITPACKER16 always emits complete halfwords, including its final
    // zero-padding.  This is the byte count that reaches the AHB side.
    packedBytesPerFrame: Math.ceil(totalBits / 16) * 2,
    compressionRatio: (PIXELS * 8) / totalBits,
    escapes,
    escapePercent: 100 * escapes / PIXELS,
    maxQuotient,
    lengthHistogram: Object.fromEntries([...histogram.entries()].sort((a, b) => a[0] - b[0])),
    words,
  };
}

function verifyDefaultReference(file, result) {
  const refFile = file.replace(/\.pgm$/i, '.reference.json');
  if (!fs.existsSync(refFile)) return;
  const ref = JSON.parse(fs.readFileSync(refFile, 'utf8'));
  if (ref.rice.length !== result.words.length)
    throw new Error(`${file}: reference Rice word count mismatch`);
  for (let i = 0; i < ref.rice.length; i++) {
    if (ref.rice[i].d !== result.words[i].d || ref.rice[i].length !== result.words[i].length)
      throw new Error(`${file}: reference mismatch at Rice word ${i}`);
  }
}

// Pack the generated codewords with the same bit ordering as BITPACKER16.
// Kept separate from encodeLengths so the rate sweep remains lightweight,
// while callers can compare complete RTL streams when desired.
function packWords(words) {
  let buffer = 0n;
  let count = 0;
  const packed = [];
  for (let i = 0; i < words.length; i++) {
    const word = words[i];
    // BITPACKER consumes nibbles (and a final 1..3-bit tail) as a small
    // integer chunk.  Appending the chunk, rather than individual low-first
    // bits, preserves the RTL's exact within-nibble ordering.
    for (let bit = 0; bit < word.length; bit += 4) {
      const n = Math.min(4, word.length - bit);
      const mask = (1n << BigInt(n)) - 1n;
      buffer = (buffer << BigInt(n)) | ((BigInt(word.d) >> BigInt(bit)) & mask);
      count += n;
      if (count >= 16) {
        packed.push({ data: Number(buffer & 0xffffn), frame_end: false });
        buffer >>= 16n;
        count -= 16;
      }
    }
    if (i === words.length - 1) {
      if (count !== 0) packed.push({ data: Number(buffer & 0xffffn), frame_end: true });
      else if (packed.length) packed[packed.length - 1].frame_end = true;
    }
  }
  return packed;
}

function parseCaps(argv) {
  const arg = argv.find(a => a.startsWith('--caps='));
  if (!arg) return Array.from({ length: 25 }, (_, i) => i + 8);
  return arg.slice('--caps='.length).split(',').map(Number);
}

function main() {
  const args = process.argv.slice(2);
  const inputArg = args.find(a => !a.startsWith('--'));
  const inputDir = inputArg || path.join(__dirname, '../../../testdata/pgm');
  const caps = parseCaps(args);
  const files = fs.readdirSync(inputDir).filter(f => f.toLowerCase().endsWith('.pgm')).sort();
  if (!files.length) throw new Error(`No PGM files found in ${inputDir}`);
  const report = [];
  console.log('dataset,cap_bits,total_bits,packed_words,bits_per_pixel,packed_bytes,unpadded_bytes,compression_ratio,escapes,escape_percent,pad_bits,max_quotient');
  for (const name of files) {
    const file = path.join(inputDir, name);
    const pixels = readPgm(file);
    for (const cap of caps) {
      const result = encodeLengths(pixels, cap);
      if (cap === 32) verifyDefaultReference(file, result);
      const row = {
        dataset: path.basename(name, path.extname(name)),
        cap_bits: cap,
        total_bits: result.totalBits,
        packed_words: result.packedWords,
        bits_per_pixel: result.bitsPerPixel,
        packed_bytes: result.packedBytesPerFrame,
        unpadded_bytes: result.unpaddedBytesPerFrame,
        compression_ratio: result.compressionRatio,
        escapes: result.escapes,
        escape_percent: result.escapePercent,
        pad_bits: result.padBits,
        max_quotient: result.maxQuotient,
        length_histogram: result.lengthHistogram,
      };
      report.push(row);
      console.log([
        row.dataset, row.cap_bits, row.total_bits, row.packed_words,
        row.bits_per_pixel.toFixed(6), row.packed_bytes, row.unpadded_bytes,
        row.compression_ratio.toFixed(3),
        row.escapes, row.escape_percent.toFixed(3), row.pad_bits, row.max_quotient,
      ].join(','));
    }
  }
  const summaries = caps.map(cap => {
    const rows = report.filter(row => row.cap_bits === cap);
    const totalBits = rows.reduce((sum, row) => sum + row.total_bits, 0);
    const totalPixels = rows.reduce((sum, row) => sum + PIXELS, 0);
    const totalEscapes = rows.reduce((sum, row) => sum + row.escapes, 0);
    return {
      cap_bits: cap,
      datasets: rows.length,
      average_bits_per_pixel: totalBits / totalPixels,
      average_packed_bytes_per_frame: rows.reduce((sum, row) => sum + row.packed_bytes, 0) / rows.length,
      average_unpadded_bytes_per_frame: rows.reduce((sum, row) => sum + row.unpadded_bytes, 0) / rows.length,
      average_packed_words_per_frame: rows.reduce((sum, row) => sum + row.packed_words, 0) / rows.length,
      escape_percent: 100 * totalEscapes / totalPixels,
      total_bits: totalBits,
      total_escapes: totalEscapes,
    };
  });
  const outFile = path.join(inputDir, 'rice_rate_sweep.json');
  fs.writeFileSync(outFile, JSON.stringify({ width: WIDTH, height: HEIGHT, k: K,
    quant_strength: QUANT_STRENGTH, sq_size: SQ_SIZE, caps,
    datasets: files.map(name => path.basename(name, path.extname(name))),
    summaries, results: report }, null, 2) + '\n');
  console.error(`wrote ${outFile}`);
}

if (require.main === module) main();
module.exports = { readPgm, encodeLengths, riceEncode, packWords };
