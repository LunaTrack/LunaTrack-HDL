'use strict';

// Rebuilds the UART control v2 golden frames (protocol/uart/CONTROL_UART.md) and
// checks their framing, COBS round trip and rejection rules. With --write it
// rewrites the frames of the vector file instead.

const assert = require('assert');
const fs = require('fs');
const path = require('path');

const vectorPath = path.join(__dirname, '../../protocol/uart/uart_golden_vectors.json');

const VERSION = 2;
const MAX_PAYLOAD = 240;
const MIN_DECODED = 8;
const MAX_ENCODED = 249;
const TYPE = {
  HELLO: 0x01, STATUS: 0x02, CONFIGURE_CAPTURE: 0x03, START_CAPTURE: 0x04, STOP_CAPTURE: 0x05,
  RESTART_CAPTURE: 0x06, SET_LOG_LEVEL: 0x10, ACK: 0x80, NACK: 0x81, EPOCH_STARTED: 0x82,
  LOG: 0x83, EVENT: 0x84
};
const REASON = { INVALID_STATE: 9 };
const FAULT = { AHB_OVERFLOW: 3 };

function crc16Ccitt(bytes) {
  let crc = 0xffff;
  for (const byte of bytes) {
    crc ^= byte << 8;
    for (let bit = 0; bit < 8; bit += 1) crc = ((crc << 1) & 0xffff) ^ ((crc & 0x8000) ? 0x1021 : 0);
  }
  return crc;
}

function cobsEncode(input) {
  const output = [0];
  let codeIndex = 0;
  let code = 1;
  for (const byte of input) {
    if (byte === 0) {
      output[codeIndex] = code;
      codeIndex = output.length;
      output.push(0);
      code = 1;
    } else {
      output.push(byte);
      code += 1;
      if (code === 0xff) {
        output[codeIndex] = code;
        codeIndex = output.length;
        output.push(0);
        code = 1;
      }
    }
  }
  output[codeIndex] = code;
  return Buffer.from(output);
}

function cobsDecode(input) {
  const output = [];
  for (let read = 0; read < input.length;) {
    const code = input[read++];
    if (code === 0 || read + code - 1 > input.length) return null;
    for (let copy = 1; copy < code; copy += 1) output.push(input[read++]);
    if (code !== 0xff && read < input.length) output.push(0);
  }
  return Buffer.from(output);
}

function u16(value) {
  const out = Buffer.alloc(2);
  out.writeUInt16LE(value);
  return out;
}

function u32(value) {
  const out = Buffer.alloc(4);
  out.writeUInt32LE(value);
  return out;
}

function entry(param, target, value) {
  const out = Buffer.alloc(6);
  out[0] = param;
  out[1] = target;
  out.writeInt32LE(value, 2);
  return out;
}

function str(text) {
  const bytes = Buffer.from(text, 'utf8');
  return Buffer.concat([Buffer.from([bytes.length]), bytes]);
}

// Decoded frame: version, type, txid, payload length, payload, CRC-16 of everything before it.
function decodedFrame(type, txid, payload) {
  assert(payload.length <= MAX_PAYLOAD);
  const head = Buffer.concat([Buffer.from([VERSION, type]), u16(txid), u16(payload.length), payload]);
  return Buffer.concat([head, u16(crc16Ccitt(head))]);
}

// Wire bytes: COBS plus the 0x00 terminator.
function wireFrame(type, txid, payload) {
  return Buffer.concat([cobsEncode(decodedFrame(type, txid, payload)), Buffer.from([0])]);
}

// Receiver checks: returns { type, txid, payload } or null.
function parse(wire) {
  if (wire.length < 2 || wire[wire.length - 1] !== 0 || wire.length - 1 > MAX_ENCODED) return null;
  const decoded = cobsDecode(wire.subarray(0, wire.length - 1));
  if (decoded === null || decoded.length < MIN_DECODED || decoded[0] !== VERSION) return null;
  const payloadBytes = decoded.readUInt16LE(4);
  if (payloadBytes > MAX_PAYLOAD || decoded.length !== MIN_DECODED + payloadBytes) return null;
  if (decoded.readUInt16LE(6 + payloadBytes) !== crc16Ccitt(decoded.subarray(0, 6 + payloadBytes))) return null;
  return { type: decoded[1], txid: decoded.readUInt16LE(2), payload: decoded.subarray(6, 6 + payloadBytes) };
}

const bitstreamPrefix = Buffer.from('ee49ede80011aabb', 'hex');
const helloResult = Buffer.concat([
  Buffer.from([VERSION]), u32(0x1a2b3c4d), Buffer.from([0, 0]), u16(0), u32(24615384),
  Buffer.from([0x03, 0x9b, 0x03, 0x9b, 0x03, 0x9b]), bitstreamPrefix, str('1.0.0+g1a2b3c4')
]);
const configureEntries = [entry(0x16, 2, 0), entry(0x18, 2, 8000), entry(0x19, 2, 32)];
const appliedEntries = [entry(0x16, 2, 0), entry(0x18, 2, 7963), entry(0x19, 2, 32)];

// [name, wire bytes, description], in file order.
const frameList = [
  ['hello', wireFrame(TYPE.HELLO, 1, Buffer.alloc(0)), 'HELLO txid 1'],
  ['ack_hello', wireFrame(TYPE.ACK, 1, Buffer.concat([Buffer.from([TYPE.HELLO]), helloResult])),
    'ACK txid 1 for HELLO: version 2, boot_id 0x1a2b3c4d, power-on, STOPPED, epoch 0, XCLK 24615384 Hz, ' +
    'three GC0308 present and configured, firmware 1.0.0+g1a2b3c4'],
  ['configure', wireFrame(TYPE.CONFIGURE_CAPTURE, 2, Buffer.concat([Buffer.from([1, 3]), ...configureEntries])),
    'CONFIGURE_CAPTURE txid 2, SET camera 2: AEC_ENABLE 0, EXPOSURE_US 8000, GAIN 32'],
  ['ack_configure',
    wireFrame(TYPE.ACK, 2, Buffer.concat([Buffer.from([TYPE.CONFIGURE_CAPTURE, 1, 3]), ...appliedEntries])),
    'ACK txid 2 for CONFIGURE_CAPTURE with the applied values'],
  ['start', wireFrame(TYPE.START_CAPTURE, 3, Buffer.alloc(0)), 'START_CAPTURE txid 3'],
  ['epoch_started', wireFrame(TYPE.EPOCH_STARTED, 3, Buffer.concat([Buffer.from([TYPE.START_CAPTURE]), u16(1)])),
    'EPOCH_STARTED txid 3, epoch 1'],
  ['nack_start_fault',
    wireFrame(TYPE.NACK, 4, Buffer.from([TYPE.START_CAPTURE, REASON.INVALID_STATE, FAULT.AHB_OVERFLOW])),
    'NACK txid 4 for START_CAPTURE in FAULT: INVALID_STATE, detail fault AHB_OVERFLOW'],
  ['set_log_level', wireFrame(TYPE.SET_LOG_LEVEL, 5, Buffer.from([3, 0])),
    'SET_LOG_LEVEL txid 5: debug, no UART0 mirror'],
  ['log', wireFrame(TYPE.LOG, 0, Buffer.concat([Buffer.from([2]), u16(0), u32(123456),
    Buffer.from('camera 2 configured')])),
  'unsolicited LOG: info, none dropped, 123456 ms'],
  ['event_booted', wireFrame(TYPE.EVENT, 0, Buffer.concat([Buffer.from([1]), u32(0x1a2b3c4d), Buffer.from([0])])),
    'unsolicited EVENT BOOTED: boot_id 0x1a2b3c4d, power-on'],
  ['log_max', wireFrame(TYPE.LOG, 0, Buffer.concat([Buffer.from([1]), u16(7), u32(1),
    Buffer.alloc(MAX_PAYLOAD - 7, 0x41)])),
  'unsolicited LOG with the largest payload (240 bytes, 233 text bytes "A"), 7 lines dropped']
];

if (process.argv.includes('--write')) {
  const vectors = {
    uart_control_version: VERSION,
    description: 'Byte-exact frames for protocol/uart/CONTROL_UART.md. hex is the wire form: COBS plus the 0x00 ' +
      'terminator.',
    frames: frameList.map(([name, bytes, description]) => ({ name, description, hex: bytes.toString('hex') }))
  };
  fs.writeFileSync(vectorPath, `${JSON.stringify(vectors, null, 2)}\n`);
  console.log(`wrote ${vectorPath}`);
  process.exit(0);
}

const vectors = require(vectorPath);
assert.equal(vectors.uart_control_version, VERSION);
assert.equal(crc16Ccitt(Buffer.from('123456789')), 0x29b1);

const golden = {};
for (const frame of vectors.frames) golden[frame.name] = Buffer.from(frame.hex, 'hex');
assert.deepEqual(Object.keys(golden).sort(), frameList.map(([name]) => name).sort());
for (const [name, bytes] of frameList) {
  assert.equal(golden[name].toString('hex'), bytes.toString('hex'), name);
  const parsed = parse(golden[name]);
  assert(parsed !== null, `${name} parses`);
  assert.equal(golden[name].indexOf(0), golden[name].length - 1, `${name} has a single terminator`);
}

// Unsolicited frames use txid 0; replies echo the request txid and start with the request type.
assert.equal(parse(golden.log).txid, 0);
assert.equal(parse(golden.event_booted).txid, 0);
assert.equal(parse(golden.ack_hello).payload[0], TYPE.HELLO);
assert.equal(parse(golden.ack_configure).txid, parse(golden.configure).txid);

// The largest frame stays within the encoded limit; one payload byte more is refused.
assert.equal(golden.log_max.length - 1, MAX_ENCODED);
assert.throws(() => decodedFrame(TYPE.LOG, 0, Buffer.alloc(MAX_PAYLOAD + 1)));

// Rejections: CRC error, version 1, wrong length field, missing terminator.
const badCrc = decodedFrame(TYPE.HELLO, 1, Buffer.alloc(0));
badCrc[badCrc.length - 1] ^= 0x01;
assert.equal(parse(Buffer.concat([cobsEncode(badCrc), Buffer.from([0])])), null);
const versionOne = decodedFrame(TYPE.HELLO, 1, Buffer.alloc(0));
versionOne[0] = 1;
versionOne.writeUInt16LE(crc16Ccitt(versionOne.subarray(0, 6)), 6);
assert.equal(parse(Buffer.concat([cobsEncode(versionOne), Buffer.from([0])])), null);
const badLength = decodedFrame(TYPE.SET_LOG_LEVEL, 5, Buffer.from([3, 0]));
badLength.writeUInt16LE(3, 4);
badLength.writeUInt16LE(crc16Ccitt(badLength.subarray(0, 8)), 8);
assert.equal(parse(Buffer.concat([cobsEncode(badLength), Buffer.from([0])])), null);
assert.equal(parse(golden.hello.subarray(0, golden.hello.length - 1)), null);

// The largest wildcard GET reply of one camera fits in one frame: 21 parameters
// (0x10-0x21 and 0x40-0x42, RAW_REG excluded) plus request type, op and count.
assert(1 + 2 + 21 * 6 <= MAX_PAYLOAD);
// The C5 splits a SET into at most 39 entries per frame.
assert.equal(Math.floor((MAX_PAYLOAD - 2) / 6), 39);

console.log('uart control v2 vectors: pass');
