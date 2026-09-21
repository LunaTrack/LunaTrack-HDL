// Service-capacity model for one shared, nibble-stepped Rice/bit-packer.
// Uses real residual traces (or forced 16-bit escapes) and one pending slot.
// Usage: node shared_entropy_scheduler_model.js [160|240] [frames] [real|escape] [nominal|varied|aligned]
'use strict';
const fs = require('fs');
const sysMHz = Number(process.argv[2] || 160);
if (![160, 240].includes(sysMHz)) throw new Error('usage: node shared_entropy_scheduler_model.js [160|240]');
const frames = Number(process.argv[3] || 1);
const pattern = process.argv[4] || 'real';
const clockCase = process.argv[5] || 'nominal';
if (!Number.isInteger(frames) || frames < 1 || !['real', 'escape'].includes(pattern) ||
    !['nominal', 'varied', 'aligned'].includes(clockCase)) throw new Error('invalid scheduler options');
const names = ['left_eye', 'right_eye', 'lower_face'];
const streams = names.map((name) => JSON.parse(fs.readFileSync(`../../testdata/pgm/${name}.reference.json`)).residuals);
const pclkMHz = clockCase === 'varied' ? [13.15, 13.70, 14.00] : [14.00, 14.00, 14.00];
const pclkPeriod = pclkMHz.map((rate) => sysMHz / rate);
const phase = clockCase === 'aligned' ? [0, 0, 0] : [0, pclkPeriod[1] * 0.37, pclkPeriod[2] * 0.73];
const nextArrival = phase.slice();
const index = [0, 0, 0];
const pending = [null, null, null];
const completed = [0, 0, 0];
let active = null;
let rr = 0;
let drops = 0;
let maxPending = 0;

function chunksForResidual(residualQ) {
  const signed = residualQ & 0x80 ? residualQ - 256 : residualQ;
  const zigzag = ((signed << 1) ^ (signed >> 7)) & 0xff;
  const q = zigzag >> 2;
  const length = q < 8 ? q + 3 : 16;
  return Math.ceil(length / 4);
}

const required = streams.map((stream) => stream.length * frames);
const maxCycles = Math.ceil(Math.max(...required) * Math.max(...pclkPeriod) + 10_000);
for (let cycle = 0; cycle < maxCycles; cycle += 1) {
  const now = cycle;
  for (let ch = 0; ch < 3; ch += 1) {
    while (index[ch] < required[ch] && nextArrival[ch] <= now) {
      if (pending[ch] !== null) drops += 1;
      else pending[ch] = { ch, chunks: pattern === 'escape' ? 4 : chunksForResidual(streams[ch][index[ch] % streams[ch].length].residual_q) };
      index[ch] += 1;
      nextArrival[ch] += pclkPeriod[ch];
    }
  }
  maxPending = Math.max(maxPending, pending.filter(Boolean).length);
  if (active !== null) {
    active.chunks -= 1;
    if (active.chunks === 0) {
      completed[active.ch] += 1;
      active = null;
    }
  }
  if (active === null) {
    for (let n = 0; n < 3; n += 1) {
      const ch = (rr + n) % 3;
      if (pending[ch] !== null) {
        active = pending[ch]; pending[ch] = null; rr = (ch + 1) % 3;
        break;
      }
    }
  }
  if (completed.every((count, ch) => count === required[ch])) {
    if (drops) throw new Error(`overflowed residual slots: ${drops}`);
    console.log(`ENTROPY SCHEDULER PASS SYS=${sysMHz}MHz frames=${frames} pattern=${pattern} clocks=${clockCase}: completed=${completed.join('/')}, max-pending=${maxPending}`);
    process.exit(0);
  }
}
throw new Error(`timeout: completed=${completed.join('/')}, drops=${drops}`);
