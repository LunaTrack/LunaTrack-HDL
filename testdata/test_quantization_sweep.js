const assert = require('node:assert/strict');
const {
  quantize,
  signedBits,
  riceCode,
  encodeFrame,
  random,
  poisson,
  addNoise,
  selectFrames,
  parseCli,
  summarize,
} = require('./quantization_sweep.js');
const path = require('node:path');

const width = 224;
const height = 224;
const pixelCount = width * height;

function expectedQuantize(x, predictor, near) {
  const residual = x - predictor;
  const denominator = 2 * near + 1;
  const maxQ = Math.floor((255 + near) / denominator);
  const candidates = [];
  for (let q = -maxQ; q <= maxQ; q++) {
    if (Math.abs(residual - denominator * q) <= near) candidates.push(q);
  }
  assert.equal(candidates.length, 1, `unique NEAR bin for residual ${residual}, NEAR=${near}`);
  const q = candidates[0] === 0 ? 0 : candidates[0];
  return { q, reconstructed: Math.max(0, Math.min(255, predictor + q * (2 * near + 1))) };
}

function checkQuantizer() {
  for (let x = 0; x < 256; x++) {
    for (let predictor = 0; predictor < 256; predictor++) {
      const actual = quantize(x, predictor, 2);
      const expected = expectedQuantize(x, predictor, 2);
      assert.deepEqual(actual, expected, `quantize(${x}, ${predictor}, 2)`);
      assert.ok(Math.abs(actual.reconstructed - x) <= 2);
    }
  }

  for (const near of [0, 1, 3, 17, 255]) {
    for (const [x, predictor] of [[0, 255], [255, 0], [0, 0], [255, 255], [103, 100], [100, 103]]) {
      assert.deepEqual(quantize(x, predictor, near), expectedQuantize(x, predictor, near));
      assert.ok(Math.abs(quantize(x, predictor, near).reconstructed - x) <= near);
    }
    const maxQ = Math.floor((255 + near) / (2 * near + 1));
    const expectedBits = Math.ceil(Math.log2(maxQ + 1)) + 1;
    assert.equal(signedBits(near), expectedBits);
  }

  // Half-step boundaries belong to the nearest signed 5-value bin.
  for (const residual of [-13, -12, -8, -7, -3, -2, 2, 3, 7, 8, 12, 13]) {
    const x = 128 + residual;
    const result = quantize(x, 128, 2);
    assert.deepEqual(result, expectedQuantize(x, 128, 2));
    assert.ok(Math.abs(result.reconstructed - x) <= 2);
  }
}

function checkRice() {
  const sqSize = 7;
  const k = 2;
  const maxBits = 16;
  for (const q of [-64, -52, -5, -1, 0, 1, 4, 5, 51, 63]) {
    const zigzag = q >= 0 ? 2 * q : -2 * q - 1;
    const quotient = Math.floor(zigzag / (1 << k));
    const escape = quotient >= maxBits - sqSize;
    const expected = escape
      ? { data: zigzag, length: maxBits, escape: true }
      : { data: (1 << k) | (zigzag % (1 << k)), length: quotient + 1 + k, escape: false };
    assert.deepEqual(riceCode(q, k, maxBits, sqSize), expected, `riceCode(${q})`);
    assert.ok(expected.data < (1 << sqSize));
  }
  assert.equal(riceCode(17, k, maxBits, sqSize).escape, false);
  assert.equal(riceCode(18, k, maxBits, sqSize).escape, true);
  assert.equal(riceCode(-18, k, maxBits, sqSize).escape, false);
  assert.equal(riceCode(-19, k, maxBits, sqSize).escape, true);
  assert.equal(riceCode(18, k, maxBits, sqSize).length, 16);
}

function checkFrame() {
  const pixels = new Uint8Array(pixelCount);
  for (let i = 0; i < pixels.length; i++) pixels[i] = (i * 29 + Math.floor(i / width) * 7) & 0xff;
  const result = encodeFrame(pixels, { near: 0, k: 2, maxBits: 16 });
  assert.ok(Number.isFinite(result.totalBits) && result.totalBits > 0);
  assert.ok(result.escapes > 0);
  assert.equal(result.bpp, result.totalBits / pixelCount);
  assert.equal(result.errorSum, 0);
  assert.equal(result.maxError, 0);
  assert.deepEqual(result.reconstructed, pixels);
  const nearResult = encodeFrame(pixels, { near: 2, k: 2, maxBits: 16 });
  assert.ok(nearResult.maxError <= 2);
  assert.equal(nearResult.reconstructed.length, pixelCount);
}

function checkRandomAndNoise() {
  const rngA = random(12345);
  const rngB = random(12345);
  for (let i = 0; i < 100; i++) assert.equal(rngA(), rngB());

  for (const lambda of [0, 0.25, 12, 30, 200]) {
    const a = random(0x12345678);
    const b = random(0x12345678);
    const samples = 20000;
    let sum = 0;
    let sumSquares = 0;
    for (let i = 0; i < samples; i++) {
      const value = poisson(lambda, a);
      assert.equal(value, poisson(lambda, b));
      sum += value;
      sumSquares += value * value;
    }
    const mean = sum / samples;
    const variance = sumSquares / samples - mean * mean;
    assert.ok(Math.abs(mean - lambda) < (lambda === 0 ? 1e-12 : Math.max(0.12, lambda * 0.03)),
      `Poisson(${lambda}) mean ${mean}`);
    if (lambda > 0) assert.ok(Math.abs(variance - lambda) < Math.max(0.35, lambda * 0.08),
      `Poisson(${lambda}) variance ${variance}`);
  }

  const source = Uint8Array.from([0, 1, 64, 128, 250, 255]);
  assert.deepEqual(addNoise(source, 0, 0, random(9)), source);
  const noisyA = addNoise(source, 3, 4, random(99));
  const noisyB = addNoise(source, 3, 4, random(99));
  assert.deepEqual(noisyA, noisyB);
  for (const pixel of noisyA) assert.ok(pixel >= 0 && pixel <= 255);
  assert.equal(source[0], 0); // Noise generation must not mutate its input.
}

function checkFrameSelection() {
  const irregular = [];
  let timestamp = 0;
  for (let i = 0; i < 100; i++) {
    irregular.push(timestamp);
    timestamp += [0.07, 0.13, 0.22, 0.08, 0.31][i % 5];
  }
  const selected = selectFrames(irregular, random(42));
  assert.equal(selected.length, 16);
  assert.deepEqual(selected, [...selected].sort((a, b) => a - b));
  for (let i = 1; i < selected.length; i++)
    assert.ok(irregular[selected[i]] - irregular[selected[i - 1]] >= 0.5);

  assert.deepEqual(selectFrames(irregular, random(42)), selected);
  assert.notDeepEqual(selectFrames(irregular, random(43)), selected);

  const longTimeline = Array.from({ length: 100 }, (_, i) => i);
  const samples = Array.from({ length: 10 }, (_, seed) => selectFrames(longTimeline, random(seed)));
  assert.ok(samples.some(frames => frames[0] !== 0), 'sampler should not always force the first frame');
  assert.ok(samples.some(frames => frames.at(-1) !== longTimeline.length - 1),
    'sampler should not always force the last frame');
  const gapPatterns = new Set(samples.map(frames => frames.slice(1).map((frame, i) => frame - frames[i]).join(',')));
  assert.ok(gapPatterns.size > 1, 'sampler should vary selected-frame gaps across seeds');

  const oneSecond = Array.from({ length: 16 }, (_, i) => i);
  for (const seed of [0, 1, 42, 0xffffffff])
    assert.deepEqual(selectFrames(oneSecond, random(seed)), oneSecond.map((_, i) => i));

  const tight = Array.from({ length: 16 }, (_, i) => i * 0.5);
  for (const seed of [0, 1, 42, 0xffffffff])
    assert.deepEqual(selectFrames(tight, random(seed)), tight.map((_, i) => i));

  const duplicateTimes = [];
  for (let i = 0; i < 40; i++) duplicateTimes.push(i, i);
  const duplicateSelection = selectFrames(duplicateTimes, random(7));
  assert.equal(duplicateSelection.length, 16);
  const selectedTimes = duplicateSelection.map(i => duplicateTimes[i]);
  assert.equal(new Set(selectedTimes).size, 16);
  for (let i = 1; i < selectedTimes.length; i++) assert.ok(selectedTimes[i] - selectedTimes[i - 1] >= 0.5);

  assert.throws(() => selectFrames(Array.from({ length: 100 }, (_, i) => i * 0.01), random(1)));
  assert.throws(() => selectFrames(Array.from({ length: 16 }, (_, i) => i * 0.49), random(1)));
  assert.throws(() => selectFrames([0, 1, Number.NaN]));
  assert.throws(() => selectFrames([0, 1, Number.POSITIVE_INFINITY]));
  assert.throws(() => selectFrames([0, 1, 0.5]));
  assert.throws(() => selectFrames('0,1,2'));
}

function checkSummary() {
  const frame = (bpp, escapes, errorSum, maxError, cleanErrorSum, cleanMaxError) => ({
    bpp,
    totalBits: bpp * pixelCount,
    escapes,
    errorSum,
    maxError,
    ...(cleanErrorSum === undefined ? {} : { cleanErrorSum, cleanMaxError }),
  });
  const results = [
    frame(1, 0, 10, 1, 20, 2),
    frame(3, pixelCount, 30, 4, 50, 6),
    frame(10, pixelCount / 2, 70, 8, 90, 11),
    frame(20, pixelCount / 4, 90, 12, 120, 15),
  ];
  const summary = summarize(results);
  assert.equal(summary.frames, 4);
  assert.equal(summary.totalBits, 34 * pixelCount);
  assert.equal(summary.averageBpp, 8.5);
  assert.equal(summary.medianBpp, 6.5);
  assert.equal(summary.totalEscapes, 1.75 * pixelCount);
  assert.equal(summary.escapeRatio, 1.75 / 4);
  assert.equal(summary.compressionRatio, 8 / 8.5);
  assert.equal(summary.averageAbsoluteError, 200 / (4 * pixelCount));
  assert.equal(summary.maxAbsoluteError, 12);
  assert.equal(summary.averageErrorPercent, 100 * summary.averageAbsoluteError / 255);
  assert.equal(summary.maxErrorPercent, 100 * 12 / 255);
  assert.equal(summary.cleanAverageAbsoluteError, 280 / (4 * pixelCount));
  assert.equal(summary.cleanMaxAbsoluteError, 15);
  assert.equal(summary.cleanAverageErrorPercent, 100 * summary.cleanAverageAbsoluteError / 255);
  assert.equal(summary.cleanMaxErrorPercent, 100 * 15 / 255);

  const withoutCleanReference = summarize(results.map(({ cleanErrorSum, cleanMaxError, ...row }) => row));
  assert.equal('cleanAverageAbsoluteError' in withoutCleanReference, false);
}

function checkCli() {
  const maxBits = parseCli(['--mode', 'sweep-max-bits', '--k', '2', '--near', '2']);
  assert.equal(maxBits.mode, 'sweep-max-bits');
  assert.equal(maxBits.k, 2);
  assert.equal(maxBits.near, 2);
  assert.equal(maxBits.outputDir, path.resolve(__dirname, 'quantization', 'sweep-max-bits'));

  const b = parseCli(['--mode', 'sweep-k', '--k-range', '0:8:2', '--max-bits', '16', '--near', '2']);
  assert.deepEqual(b.kRange, [0, 2, 4, 6, 8]);
  const bList = parseCli(['--mode', 'sweep-k', '--k-range', '0,2,4', '--max-bits', '16', '--near', '2']);
  assert.deepEqual(bList.kRange, [0, 2, 4]);
  const c = parseCli(['--mode', 'sweep-near', '--near-range', '0,1,2,3', '--max-bits', '16', '--k', '2']);
  assert.deepEqual(c.nearRange, [0, 1, 2, 3]);
  const normal = parseCli(['--mode', 'normal', '--k', '2', '--max-bits', '16', '--near', '2']);
  assert.equal(normal.mode, 'normal');
  assert.equal(normal.outputDir, path.resolve(__dirname, 'quantization', 'normal'));
  assert.equal(normal.inputDir, path.resolve(__dirname));
  for (const oldMode of ['A', 'B', 'C', 'D'])
    assert.throws(() => parseCli(['--mode', oldMode, '--k', '2', '--max-bits', '16', '--near', '2']));

  assert.throws(() => parseCli(['--mode', 'sweep-max-bits', '--near', '2']));
  assert.throws(() => parseCli(['--mode', 'sweep-max-bits', '--k', '2']));
  assert.throws(() => parseCli(['--mode', 'normal', '--k', '9', '--max-bits', '16', '--near', '2']));
  assert.throws(() => parseCli(['--mode', 'normal', '--k', '7', '--max-bits', '16', '--near', '2']));
  assert.throws(() => parseCli(['--mode', 'normal', '--k', '2', '--max-bits', '7', '--near', '2']));
  assert.throws(() => parseCli(['--mode', 'normal', '--k', '2', '--max-bits', '33', '--near', '2']));
  assert.throws(() => parseCli(['--mode', 'normal', '--k', '2', '--max-bits', '16', '--near', '256']));
  assert.throws(() => parseCli(['--mode', 'sweep-k', '--k', '2', '--max-bits', '16', '--near', '2']));
  assert.throws(() => parseCli(['--mode', 'sweep-near', '--near-range', '0:4', '--max-bits', '16', '--k', '2', '--near', '2']));
  assert.throws(() => parseCli(['--mode', 'normal', '--k', '2', '--max-bits', '16', '--near', '2', '--k-range', '0:4']));
  assert.throws(() => parseCli(['--mode', 'sweep-k', '--k-range', '4:0', '--max-bits', '16', '--near', '2']));
  assert.throws(() => parseCli(['--mode', 'normal', '--k', '2', '--max-bits', '16', '--near', '2', '--shot-noise', '0.0000001']));
  assert.throws(() => parseCli(['--mode', 'normal', '--k', '2', '--max-bits', '16', '--near', '2', '--read-noise', '-1']));
  assert.deepEqual(parseCli(['--help']), { help: true });
}

checkQuantizer();
checkRice();
checkFrame();
checkRandomAndNoise();
checkFrameSelection();
checkSummary();
checkCli();
console.log('PASS quantization sweep unit checks');
