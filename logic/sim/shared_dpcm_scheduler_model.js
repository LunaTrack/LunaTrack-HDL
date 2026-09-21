// Throughput-only model for a genuinely shared DPCM datapath.
//
// This deliberately contains no MED, quantization, or BRAM data arithmetic.
// It proves the control property needed before RTL work: three PCLK sources
// can feed one fetch -> MED -> quant -> writeback token pipeline while every
// camera keeps only its unavoidable spatial context, local line address, and
// one capture slot.  A camera may not issue its next pixel until its prior
// writeback commits, and its one line-buffer port may not read and write in
// the same SYSCLK.
//
// Usage: node logic/sim/shared_dpcm_scheduler_model.js [160|240] [aligned]

'use strict';

const sysMHz = Number(process.argv[2] || 160);
if (sysMHz !== 160 && sysMHz !== 240) {
  throw new Error('usage: node shared_dpcm_scheduler_model.js [160|240]');
}

const cameras = 3;
const width = 224;
const height = 224;
const pixelsPerCamera = width * height;
const pclkMHz = 14;
const alignedSources = process.argv[3] === 'aligned';

// Express both clocks in units of 1/(SYSCLK * PCLK).  One SYSCLK is PCLK
// units; one PCLK is SYSCLK units, so all source arrivals are exact integers.
const sysPeriod = pclkMHz;
const pclkPeriod = sysMHz;
const phase = alignedSources ? [0, 0, 0] :
  [0, Math.floor(pclkPeriod / 3), Math.floor((2 * pclkPeriod) / 3)];

const pending = Array(cameras).fill(null);
const expected = Array(cameras).fill(0);
const committed = Array(cameras).fill(0);
const busy = Array(cameras).fill(false);
const nextPclkTime = phase.slice();
const sourceIndex = Array(cameras).fill(0);
const localX = Array(cameras).fill(0);
const firstRow = Array(cameras).fill(true);

// These are the only global transient token registers in the architecture.
let fetch = null;
let med = null;
let quant = null;
let writeback = null;

let drops = 0;
let readWriteConflicts = 0;
let dependencyViolations = 0;
let maxPending = 0;
let issued = 0;

function chooseCamera(blockedCamera) {
  for (let offset = 0; offset < cameras; offset += 1) {
    const camera = (issued + offset) % cameras;
    if (pending[camera] !== null && !busy[camera] && camera !== blockedCamera) {
      return camera;
    }
  }
  return null;
}

// Run until every source pixel has committed.  The guard catches accidental
// scheduler deadlock independently of the expected completion count.
const maxCycles = pixelsPerCamera * 40;
for (let cycle = 0; cycle < maxCycles; cycle += 1) {
  const now = cycle * sysPeriod;

  // PCLK capture uses only one pending slot per camera.  The RTL synchronizer
  // merely adds a fixed delay; it cannot improve a full-slot condition, so
  // this is the relevant capacity check.
  for (let camera = 0; camera < cameras; camera += 1) {
    while (sourceIndex[camera] < pixelsPerCamera && nextPclkTime[camera] <= now) {
      if (pending[camera] !== null) {
        drops += 1;
      } else {
        pending[camera] = { camera, sequence: sourceIndex[camera] };
      }
      sourceIndex[camera] += 1;
      nextPclkTime[camera] += pclkPeriod;
    }
  }

  maxPending = Math.max(maxPending, pending.filter(Boolean).length);

  const writeCamera = writeback ? writeback.camera : null;
  if (writeback !== null) {
    if (writeback.sequence !== expected[writeCamera]) dependencyViolations += 1;
    expected[writeCamera] += 1;
    committed[writeCamera] += 1;
    busy[writeCamera] = false;
  }

  // Advance the one-register-per-stage pipeline.  A token carries only
  // camera ID, address/edge flags, and data in RTL; full x/y values are not
  // required after capture.  This model tracks only camera/sequence.
  writeback = quant;
  quant = med;
  med = fetch;
  fetch = null;

  const selected = chooseCamera(writeCamera);
  if (selected !== null) {
    if (selected === writeCamera) readWriteConflicts += 1;
    const token = pending[selected];
    pending[selected] = null;
    if (busy[selected]) dependencyViolations += 1;
    busy[selected] = true;

    // Local x/first-row state replaces propagated pixel_x/pixel_y.  Update
    // on issue, not on writeback: source order is fixed by the capture slot.
    token.addr = localX[selected];
    token.x0 = token.addr === 0;
    token.y0 = firstRow[selected];
    localX[selected] += 1;
    if (localX[selected] === width) {
      localX[selected] = 0;
      firstRow[selected] = false;
    }
    fetch = token;
    issued += 1;
  }

  if (committed.every((count) => count === pixelsPerCamera)) {
    if (drops || readWriteConflicts || dependencyViolations) {
      throw new Error(`scheduler failure: drops=${drops} rw=${readWriteConflicts} dep=${dependencyViolations}`);
    }
    console.log(
      `SCHEDULER PASS SYS=${sysMHz}MHz ${alignedSources ? 'aligned' : 'phase-shifted'}: ` +
      `issued=${issued}, committed=${committed.join('/')}, ` +
      `max-pending=${maxPending}, pipeline=fetch->MED->quant->writeback`
    );
    process.exit(0);
  }
}

throw new Error(`scheduler timeout: issued=${issued}, committed=${committed.join('/')}, drops=${drops}`);
