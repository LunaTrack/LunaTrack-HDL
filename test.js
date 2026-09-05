#!/usr/bin/env node
/**
 * JPEG-LS style still-image compressor
 * ------------------------------------
 * Pipeline:
 *   1. Load a 96x96 8-bit grayscale image stored as whitespace/newline
 *      separated hex bytes (image.hex).
 *   2. MED (Median Edge Detector) prediction, exactly matching the
 *      Verilog `med_predictor` function.
 *   3. DPCM: residual = X - X_hat, using RECONSTRUCTED neighbors
 *      (A, B, C) for context — not the original pixels.
 *   4. NEAR (near-lossless) quantization of the residual, JPEG-LS style,
 *      matching the Verilog `near_quantize` task. NEAR = 2.
 *   5. Rice/Golomb coding of the quantized residual with K = 2,
 *      matching the Verilog `RICE_VAR32` module (zig-zag map + escape
 *      code so a codeword never exceeds 32 bits).
 *   6. Bit-packing of all codewords into a byte stream.
 *
 * Usage:
 *   node encode.js [input.hex] [output.bin]
 *
 * Defaults: input.hex = "image.hex", output.bin = "out.bin"
 */

"use strict";
const fs = require("fs");
const path = require("path");

// ----------------------------------------------------------------------
// Constants (mirrors the `consts::` package used in the Verilog)
// ----------------------------------------------------------------------
const WIDTH = 96;
const HEIGHT = 96;

const NEAR = 2; // near-lossless constant
const NEAR_DENOM = 2 * NEAR + 1; // JPEG-LS quantization bin width = 2*NEAR+1 = 5

// $clog2 emulation (matches SystemVerilog semantics: clog2(1) = 0).
function clog2(n) {
  if (n <= 1) return 0;
  let v = n - 1;
  let r = 0;
  while (v > 0) {
    v = v >>> 1;
    r++;
  }
  return r;
}

// localparam int SQ_SIZE = $clog2((255 + NEAR) / NEAR_DENOM + 1) + 1;
// Integer division truncates (matches SV `int` division), same as the RTL.
const SQ_SIZE = clog2(Math.floor((255 + NEAR) / NEAR_DENOM) + 1) + 1; // = 7 for NEAR=2
const K = 2; // Rice parameter

// ----------------------------------------------------------------------
// 1. Read the hex image
// ----------------------------------------------------------------------
function readHexImage(filePath, width, height) {
  const raw = fs.readFileSync(filePath, "utf8");

  // Pull out every hex byte pair, ignoring newlines/spaces/any other
  // separators that might be present in the file.
  const hexBytes = raw.match(/[0-9a-fA-F]{2}/g);
  if (!hexBytes) {
    throw new Error(`No hex byte pairs found in ${filePath}`);
  }

  const expected = width * height;
  if (hexBytes.length < expected) {
    throw new Error(
      `Expected ${expected} bytes (${width}x${height}) but only found ${hexBytes.length} in ${filePath}`,
    );
  }
  if (hexBytes.length > expected) {
    console.warn(
      `Warning: found ${hexBytes.length} bytes, more than the expected ${expected}; extra bytes ignored.`,
    );
  }

  const img = new Array(height);
  let idx = 0;
  for (let y = 0; y < height; y++) {
    const row = new Uint8Array(width);
    for (let x = 0; x < width; x++) {
      row[x] = parseInt(hexBytes[idx++], 16);
    }
    img[y] = row;
  }
  return img;
}

// ----------------------------------------------------------------------
// 2. MED predictor (matches `med_predictor` 1:1)
// ----------------------------------------------------------------------
function medPredictor(pixelX, pixelY, A, B, C) {
  if (pixelY === 0) {
    if (pixelX === 0) {
      return 0x80; // top-left corner
    }
    return A; // top row (y==0, x>0)
  } else {
    if (pixelX === 0) {
      return B; // left column (x==0, y>0)
    }
    let maxAB, minAB;
    if (A > B) {
      maxAB = A;
      minAB = B;
    } else {
      maxAB = B;
      minAB = A;
    }

    if (C >= maxAB) {
      return minAB;
    } else if (C <= minAB) {
      return maxAB;
    } else {
      // A + B - C, guaranteed >= 0 by MED, and <= 255 as well.
      return (A + B - C) & 0xff;
    }
  }
}

// ----------------------------------------------------------------------
// 3 & 4. DPCM + NEAR quantization (matches `near_quantize` 1:1)
// ----------------------------------------------------------------------
function nearQuantize(residual, xHat) {
  // residual is a signed value in [-255, 255] (s9 in the RTL)
  let residualQ;
  if (residual > 0) {
    residualQ = Math.floor((residual + NEAR) / NEAR_DENOM);
  } else {
    residualQ = -Math.floor((-residual + NEAR) / NEAR_DENOM);
  }

  let reconPixel = xHat + residualQ * NEAR_DENOM;
  if (reconPixel < 0) reconPixel = 0;
  else if (reconPixel > 255) reconPixel = 255;

  // res_q = residual_q[SQ_SIZE-1:0] -> truncate/wrap into SQ_SIZE bits,
  // then reinterpret as signed (two's complement) for later stages.
  const mask = (1 << SQ_SIZE) - 1;
  let resQ = residualQ & mask;
  const signBit = 1 << (SQ_SIZE - 1);
  if (resQ & signBit) resQ -= 1 << SQ_SIZE; // sign-extend to JS number

  return { resQ, reconPixel };
}

// ----------------------------------------------------------------------
// 5. Rice / Golomb-Rice encoding (matches `RICE_VAR32` 1:1)
//    Returns { code, length } where `code` is a normal unsigned integer
//    whose binary representation is exactly `length` bits wide (i.e.
//    code < 2^length), same semantics as output_data.d/.length in RTL.
// ----------------------------------------------------------------------
function riceEncode(residualQ, k = K, sqSize = SQ_SIZE) {
  // Zig-zag map: signed sqSize-bit value -> unsigned sqSize-bit value.
  // positive -> even, negative -> odd (mirrors the Verilog shift+xor).
  // IMPORTANT: `residual_u` (uqsize) is the SAME bit width as `residual_q`
  // (sqsize) in the RTL — the left-shift-by-1 overflow bit is truncated
  // away, not grown into an extra bit. Zig-zag is a bijection on an
  // n-bit range, so no width growth is needed or correct here.
  const mask = (1 << sqSize) - 1;
  const rq = residualQ & mask; // residual_q as an unsigned sqSize-bit pattern
  const signBit = (rq >>> (sqSize - 1)) & 1;
  const shifted = (rq << 1) & mask; // truncate overflow bit within the same sqSize width
  const residualU = shifted ^ (signBit ? mask : 0);

  const q = residualU >>> k;
  const r = residualU & ((1 << k) - 1);

  const qThresh = 32 - sqSize;

  if (q < qThresh) {
    const code = ((1 << k) | r) >>> 0;
    const length = q + 1 + k;
    return { code, length };
  } else {
    // Escape: qThresh zero bits (no stop bit) followed by the raw
    // sqSize-bit unsigned residual, total width fixed at 32 bits.
    const code = residualU >>> 0;
    const length = 32;
    return { code, length };
  }
}

// ----------------------------------------------------------------------
// 6. Bit packing
//
//    Codewords are appended so that the FIRST codeword's bits land at
//    the LEAST significant end of the stream, and each new codeword is
//    stacked immediately above the previous ones (shift-and-OR growth).
//    Within a single codeword, normal binary order is kept (its own
//    top bit is that codeword's MSB, its own bottom bit is its LSB).
//
//    Example (from spec): codewords a(4b) b(3b) c(5b) d(6b) e(2b) packed
//    into 16-bit words, first word (MSB..LSB) = dddd ccccc bbb aaaa,
//    second word continues with ......eedd, i.e. the very last bit
//    written overall ends up as the LSB of the whole stream, exactly
//    like writing out a binary literal 0b...110111 where the final
//    written digit is the LSB.
//
//    Implemented here as a growing bit accumulator (BigInt, to safely
//    hold codewords up to 32 bits plus up to 7 leftover bits without
//    overflowing JS's 32-bit bitwise-operator range) that is drained
//    into output bytes 8 bits at a time from the LSB side.
// ----------------------------------------------------------------------
class BitWriter {
  constructor() {
    this.acc = 0n;
    this.accBits = 0;
    this.bytes = [];
    this.totalBits = 0;
  }

  writeBits(value, length) {
    // Place `value` (length bits, normal binary order) immediately
    // above whatever is already sitting in the accumulator.
    this.acc |= BigInt(value) << BigInt(this.accBits);
    this.accBits += length;
    this.totalBits += length;

    while (this.accBits >= 8) {
      const byte = Number(this.acc & 0xffn);
      this.bytes.push(byte);
      this.acc >>= 8n;
      this.accBits -= 8;
    }
  }

  finish() {
    if (this.accBits > 0) {
      // Remaining bits occupy the LSB side of the final byte; the
      // unused upper bits are left as 0 (padding), matching the
      // trailing "....." zeros shown in the spec's example.
      const byte = Number(this.acc & ((1n << BigInt(this.accBits)) - 1n));
      this.bytes.push(byte);
      this.acc = 0n;
      this.accBits = 0;
    }
    return Buffer.from(this.bytes);
  }
}

// ----------------------------------------------------------------------
// Main pipeline
// ----------------------------------------------------------------------
function encodeImage(img, width, height) {
  // Reconstructed image buffer — DPCM context must use reconstructed
  // pixels, not the originals, per the spec.
  const recon = new Array(height);
  for (let y = 0; y < height; y++) recon[y] = new Uint8Array(width);

  const bw = new BitWriter();
  let escapeCount = 0;
  let codewordCount = 0;

  let i = 0;

  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      const X = img[y][x];

      // Reconstructed causal neighbors (0 when out of range / unused
      // by med_predictor's branching, matching the RTL's "don't care").
      const A = x > 0 ? recon[y][x - 1] : 0;
      const B = y > 0 ? recon[y - 1][x] : 0;
      const C = x > 0 && y > 0 ? recon[y - 1][x - 1] : 0;

      const xHat = medPredictor(x, y, A, B, C);

      const residual = X - xHat; // signed, s9 range [-255, 255]

      const { resQ, reconPixel } = nearQuantize(residual, xHat);
      recon[y][x] = reconPixel;

      const { code, length } = riceEncode(resQ);
      if (length === 32) escapeCount++;
      codewordCount++;

      //   if (y == 2) console.log(x, y, length, code, resQ);
      //   if (length == 32) console.log(x, y);

      //   console.log(code, length);
      //   if (i++ > 10) process.exit(0);

      bw.writeBits(code, length);
    }
  }

  const buffer = bw.finish();
  return { buffer, totalBits: bw.totalBits, codewordCount, escapeCount, recon };
}

// ----------------------------------------------------------------------
// CLI entry point
// ----------------------------------------------------------------------
function main() {
  const inputPath = process.argv[2] || "image.hex";
  const outputPath = process.argv[3] || "out.bin";

  console.log(`Reading ${inputPath} ...`);
  const img = readHexImage(inputPath, WIDTH, HEIGHT);

  console.log(
    `Constants: NEAR=${NEAR}, NEAR_DENOM=${NEAR_DENOM}, SQ_SIZE=${SQ_SIZE}, K=${K}`,
  );
  console.log(
    "Encoding (MED predict -> DPCM -> NEAR quantize -> Rice -> pack) ...",
  );
  const { buffer, totalBits, codewordCount, escapeCount } = encodeImage(
    img,
    WIDTH,
    HEIGHT,
  );

  fs.writeFileSync(outputPath, buffer);

  const originalBits = WIDTH * HEIGHT * 8;
  console.log("----------------------------------------");
  console.log(`Pixels encoded   : ${codewordCount}`);
  console.log(`Escape codewords : ${escapeCount}`);
  console.log(
    `Original size    : ${originalBits} bits (${originalBits / 8} bytes)`,
  );
  console.log(`Encoded size     : ${totalBits} bits (${buffer.length} bytes)`);
  console.log(`Compression ratio: ${(originalBits / totalBits).toFixed(3)}x`);
  console.log(`Output written to: ${path.resolve(outputPath)}`);
}

if (require.main === module) {
  try {
    main();
  } catch (err) {
    console.error("Error:", err.message);
    process.exit(1);
  }
}

module.exports = {
  readHexImage,
  medPredictor,
  nearQuantize,
  riceEncode,
  BitWriter,
  encodeImage,
  SQ_SIZE,
  NEAR_DENOM,
  clog2,
};
