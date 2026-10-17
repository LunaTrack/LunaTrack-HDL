'use strict';

const assert = require('assert');
const crypto = require('crypto');
const vectors = require('../../protocol/v1/golden_vectors.json');
const vectorsV2 = require('../../protocol/v2/golden_vectors.json');

const MAGIC = 0xC532;
const VERSION = 1;
const HEADER_BYTES = 20;
const VERSION_V2 = 2;
const HEADER_BYTES_V2 = 18;
const CHUNK_BYTES = 1400;

function crc32Ieee(bytes) {
  let crc = 0xffffffff;
  for (const byte of bytes) {
    crc ^= byte;
    for (let bit = 0; bit < 8; bit += 1) {
      crc = (crc >>> 1) ^ ((crc & 1) ? 0xedb88320 : 0);
    }
  }
  return (crc ^ 0xffffffff) >>> 0;
}

function crc16Ccitt(bytes) {
  let crc = 0xffff;
  for (const byte of bytes) {
    crc ^= byte << 8;
    for (let bit = 0; bit < 8; bit += 1) {
      crc = ((crc << 1) & 0xffff) ^ ((crc & 0x8000) ? 0x1021 : 0);
    }
  }
  return crc;
}

function buildRecord(stream, epoch, sequence, frameId, frameFlags, payload) {
  assert.equal(payload.length, CHUNK_BYTES);
  const record = Buffer.alloc(HEADER_BYTES + payload.length);
  record.writeUInt16LE(MAGIC, 0);
  record[2] = VERSION;
  record[3] = stream;
  record.writeUInt16LE(epoch, 4);
  record.writeUInt16LE(0, 6);
  record.writeUInt32LE(sequence, 8);
  record.writeUInt16LE(payload.length, 12);
  record[14] = frameId;
  record[15] = frameFlags;
  record.writeUInt32LE(crc32Ieee(Buffer.concat([record.subarray(0, 16), payload])), 16);
  payload.copy(record, HEADER_BYTES);
  return record;
}

function validateRecord(record) {
  if (record.length !== HEADER_BYTES + CHUNK_BYTES ||
      record.readUInt16LE(0) !== MAGIC || record[2] !== VERSION ||
      record[3] > 2 || record.readUInt16LE(12) !== CHUNK_BYTES ||
      (record[15] & ~0x03) !== 0) return false;
  return record.readUInt32LE(16) ===
    crc32Ieee(Buffer.concat([record.subarray(0, 16), record.subarray(20)]));
}

function cobsEncode(input) {
  const output = [];
  let codeIndex = 0;
  let code = 1;
  output.push(0);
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
    assert(code !== 0 && read + code - 1 <= input.length);
    for (let copy = 1; copy < code; copy += 1) output.push(input[read++]);
    if (code !== 0xff && read < input.length) output.push(0);
  }
  return Buffer.from(output);
}

assert.equal(crc32Ieee(Buffer.from('123456789')), 0xcbf43926);
assert.equal(crc16Ccitt(Buffer.from('123456789')), 0x29b1);
assert.equal(crc32Ieee(Buffer.from('123456789')).toString(16),
  vectors.crc32_ieee_ascii_123456789);
assert.equal(crc16Ccitt(Buffer.from('123456789')).toString(16),
  vectors.crc16_ccitt_false_ascii_123456789);

const payload = Buffer.from(Array.from({ length: CHUNK_BYTES }, (_, i) => i & 0xff));
const record = buildRecord(2, 0x1234, 0x89abcdef, 4, 0x03, payload);
assert.equal(record.length, 1420);
assert.equal(record.readUInt16LE(0), MAGIC);
assert.equal(record.readUInt32LE(8), 0x89abcdef);
assert.equal(record[14], 4);
assert.equal(record[15], 0x03);
assert(validateRecord(record));
assert.equal(record.readUInt32LE(16).toString(16),
  vectors.record_incrementing_payload.crc32_ieee);
assert.equal(crypto.createHash('sha256').update(record).digest('hex'),
  vectors.record_incrementing_payload.record_sha256);
record[142] ^= 0x01;
assert(!validateRecord(record));

// Data record v2: 18-byte header, CRC-32 at offset 14 over bytes 0-13 + payload.
function buildRecordV2(stream, epoch, sequence, payload) {
  assert.equal(payload.length, CHUNK_BYTES);
  const record = Buffer.alloc(HEADER_BYTES_V2 + payload.length);
  record.writeUInt16LE(MAGIC, 0);
  record[2] = VERSION_V2;
  record[3] = stream;
  record.writeUInt16LE(epoch, 4);
  record.writeUInt16LE(0, 6);
  record.writeUInt32LE(sequence, 8);
  record.writeUInt16LE(payload.length, 12);
  record.writeUInt32LE(crc32Ieee(Buffer.concat([record.subarray(0, 14), payload])), 14);
  payload.copy(record, HEADER_BYTES_V2);
  return record;
}

function validateRecordV2(record) {
  if (record.length !== HEADER_BYTES_V2 + CHUNK_BYTES ||
      record.readUInt16LE(0) !== MAGIC || record[2] !== VERSION_V2 ||
      record[3] > 2 || record.readUInt16LE(6) !== 0 ||
      record.readUInt16LE(12) !== CHUNK_BYTES) return false;
  return record.readUInt32LE(14) ===
    crc32Ieee(Buffer.concat([record.subarray(0, 14), record.subarray(18)]));
}

const recordV2 = buildRecordV2(vectorsV2.record.stream_id, vectorsV2.record.capture_epoch,
  vectorsV2.record.sequence, payload);
assert.equal(recordV2.length, vectorsV2.record_bytes);
assert.equal(recordV2.subarray(0, vectorsV2.header_bytes).toString('hex'),
  vectorsV2.record.header_hex);
assert.equal(recordV2.readUInt32LE(14).toString(16).padStart(8, '0'),
  vectorsV2.record.crc32_hex);
assert(validateRecordV2(recordV2));
assert(!validateRecord(recordV2), 'v1 validator must reject a v2 record');
const flagged = Buffer.from(recordV2);
flagged.writeUInt16LE(1, 6);
flagged.writeUInt32LE(crc32Ieee(Buffer.concat([flagged.subarray(0, 14), flagged.subarray(18)])), 14);
assert(!validateRecordV2(flagged), 'nonzero reserved flags must be rejected even with a valid CRC');
recordV2[142] ^= 0x01;
assert(!validateRecordV2(recordV2));

const control = Buffer.from([1, 6, 0x34, 0x12, 2, 0, 0xaa, 0x55, 0, 0]);
control.writeUInt16LE(crc16Ccitt(control.subarray(0, 8)), 8);
assert.deepEqual(cobsDecode(cobsEncode(control)), control);
assert.equal(control.toString('hex'), vectors.uart_restart_capture.decoded_hex);
assert.equal(cobsEncode(control).toString('hex'),
  vectors.uart_restart_capture.cobs_hex_without_terminator);

function validatePcControl(datagram) {
  if (datagram.length < 14 || datagram.readUInt16LE(0) !== 0xc543 ||
      datagram[2] !== 1 || (datagram[4] & ~0x03) !== 0 ||
      datagram.readUInt16LE(10) > 48 ||
      datagram.length !== 14 + datagram.readUInt16LE(10)) return false;
  return datagram.readUInt16LE(datagram.length - 2) ===
    crc16Ccitt(datagram.subarray(0, datagram.length - 2));
}

const pcControl = Buffer.from(vectors.pc_c5_restart_capture.datagram_hex, 'hex');
assert(validatePcControl(pcControl));
pcControl[12] ^= 0x01;
assert(!validatePcControl(pcControl));

console.log('transport protocol vectors: pass');
