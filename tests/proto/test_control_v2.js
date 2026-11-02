'use strict';

// Rebuilds every control v2 golden vector from its inputs (protocol/v2/CONTROL_UDP.md)
// and checks verification, tamper rejection, the txid replay window and the
// encrypted data record (protocol/v2/DATA_RECORD.md). With --write it rewrites
// the derived keys, messages and encrypted record of the vector file instead.

const assert = require('assert');
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');

const vectorPath = path.join(__dirname, '../../protocol/v2/control_golden_vectors.json');
const vectors = require(vectorPath);
const recordVectors = require('../../protocol/v2/golden_vectors.json');

const MAGIC = 0xc543;
const VERSION = 2;
const HEADER_BYTES = 12;
const TRAILER_BYTES = 16;
const MAX_BODY_BYTES = 256;
const RESPONSE = 0x01;
const NACK = 0x02;
const MODE = 0x04;
const ENCRYPT_DATA = 0x08;
const TAKEOVER = 0x10;
const TYPE = {
  STATUS: 0x02, CONFIGURE_CAPTURE: 0x03, START_CAPTURE: 0x04, STOP_CAPTURE: 0x05,
  RESTART_CAPTURE: 0x06, CONFIGURE_DEVICE: 0x07, DEVICE_INFO: 0x08, DEVICE_ACTION: 0x09,
  UPDATE_BEGIN: 0x0a, UPDATE_STATUS: 0x0b, LOG_READ: 0x0c, DISCONNECT: 0x0d, DISCOVERY: 0x20, HANDSHAKE: 0x21,
  PING: 0x22, PROBE: 0x23, ACK: 0x80, NACK: 0x81, EPOCH_STARTED: 0x82, LOG: 0x83, EVENT: 0x84, LOG_DATA: 0x85
};
const ACTION = { LOG_DELIVERED: 7 };
const AREA = { RECORDING: 1 };
const MAX_LOG_PART_BYTES = 242;
const MAX_CHUNK_DATA_BYTES = 237;
const PART_MORE = 0x80;
const CHUNK_END = 0x01;
const REASON = { DENIED: 11, IN_USE: 13 };
const EVENT = { CONNECTION_ENDING: 8 };
const ENDING = { TAKEN_OVER: 1 };
const OP = { GET: 0, SET: 1, SAVE: 2 };
const LABEL_HANDSHAKE = Buffer.from('FV2HS');
const LABEL_MESSAGE = Buffer.from('FV2MS');
const LABEL_DATA = Buffer.from('FV2DK');

function hmac(key, ...parts) {
  return crypto.createHmac('sha256', key).update(Buffer.concat(parts)).digest();
}

function str(text) {
  const bytes = Buffer.from(text, 'utf8');
  return Buffer.concat([Buffer.from([bytes.length]), bytes]);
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

// One numeric configure entry: param, target, value (i32).
function entry(param, target, value) {
  const out = Buffer.alloc(6);
  out[0] = param;
  out[1] = target;
  out.writeInt32LE(value, 2);
  return out;
}

function configureBody(conn, op, entries) {
  return Buffer.concat([conn, Buffer.from([op, entries.length]), ...entries]);
}

// LOG body: conn_id, source, level, dropped, uptime, part byte, text of this part.
function logBody(conn, source, level, dropped, uptimeMs, part, text) {
  return Buffer.concat([conn, Buffer.from([source, level]), u16(dropped), u32(uptimeMs), Buffer.from([part]),
    str(text)]);
}

// LINE record of docs/DIAGNOSTIC_LOGS.md: length, kind 1, zero, uptime, source, level, dropped, text.
function lineRecord(uptimeMs, source, level, dropped, text) {
  const textBytes = Buffer.from(text, 'utf8');
  return Buffer.concat([u16(12 + textBytes.length), Buffer.from([1, 0]), u32(uptimeMs), Buffer.from([source, level]),
    u16(dropped), textBytes]);
}

// Log chunk: area, flags, generation, offset, total, record stream bytes.
function logChunk(area, flags, generation, offset, total, data) {
  assert(data.length <= MAX_CHUNK_DATA_BYTES);
  return Buffer.concat([Buffer.from([area, flags]), u32(generation), u32(offset), u32(total), data]);
}

function header(type, flags, attempt, txid, body) {
  const out = Buffer.alloc(HEADER_BYTES);
  out.writeUInt16LE(MAGIC, 0);
  out[2] = VERSION;
  out[3] = type;
  out[4] = flags;
  out[5] = attempt;
  out.writeUInt32LE(txid, 6);
  out.writeUInt16LE(body.length, 10);
  return out;
}

// trailer: undefined for DISCOVERY/PROBE, 'zero' for a rejected HANDSHAKE, else { key, label }.
function packet(type, flags, attempt, txid, body, trailer) {
  assert(body.length <= MAX_BODY_BYTES);
  const hdr = header(type, flags, attempt, txid, body);
  if (trailer === undefined) return Buffer.concat([hdr, body]);
  if (trailer === 'zero') return Buffer.concat([hdr, body, Buffer.alloc(TRAILER_BYTES)]);
  return Buffer.concat([hdr, body, hmac(trailer.key, trailer.label, hdr, body).subarray(0, TRAILER_BYTES)]);
}

// Splits a trailer-carrying datagram and checks the framing rules.
function split(datagram) {
  if (datagram.length < HEADER_BYTES || datagram.readUInt16LE(0) !== MAGIC || datagram[2] !== VERSION ||
      datagram[5] === 0 || (datagram[4] & ~0x1f) !== 0) return null;
  const bodyBytes = datagram.readUInt16LE(10);
  if (bodyBytes > MAX_BODY_BYTES || datagram.length !== HEADER_BYTES + bodyBytes + TRAILER_BYTES) return null;
  return {
    header: datagram.subarray(0, HEADER_BYTES),
    body: datagram.subarray(HEADER_BYTES, HEADER_BYTES + bodyBytes),
    trailer: datagram.subarray(HEADER_BYTES + bodyBytes)
  };
}

function verify(datagram, key, label) {
  const parts = split(datagram);
  if (parts === null) return false;
  const expected = hmac(key, label, parts.header, parts.body).subarray(0, TRAILER_BYTES);
  return crypto.timingSafeEqual(expected, parts.trailer);
}

// C5-side 64-entry sliding window; returns 'new', 'duplicate' or 'drop'.
class ReplayWindow {
  constructor() {
    this.highest = 0;
    this.seen = 0n;
  }

  check(txid) {
    if (txid === 0) return 'drop';
    if (txid > this.highest) {
      const shift = BigInt(txid - this.highest);
      this.seen = shift >= 64n ? 1n : ((this.seen << shift) | 1n) & 0xffffffffffffffffn;
      this.highest = txid;
      return 'new';
    }
    const offset = this.highest - txid;
    if (offset >= 64) return 'drop';
    const bit = 1n << BigInt(offset);
    if (this.seen & bit) return 'duplicate';
    this.seen |= bit;
    return 'new';
  }
}

function crc32Ieee(bytes) {
  let crc = 0xffffffff;
  for (const byte of bytes) {
    crc ^= byte;
    for (let bit = 0; bit < 8; bit += 1) crc = (crc >>> 1) ^ ((crc & 1) ? 0xedb88320 : 0);
  }
  return (crc ^ 0xffffffff) >>> 0;
}

// Initial AES-CTR counter block of a data record: stream, epoch, sequence, zero, block index 0.
function counterBlock(stream, epoch, sequence) {
  const block = Buffer.alloc(16);
  block[0] = stream;
  block.writeUInt16LE(epoch, 1);
  block.writeUInt32LE(sequence, 3);
  return block;
}

function aesCtr(dataKey, stream, epoch, sequence, bytes) {
  const cipher = crypto.createCipheriv('aes-128-ctr', dataKey, counterBlock(stream, epoch, sequence));
  return Buffer.concat([cipher.update(bytes), cipher.final()]);
}

const input = vectors.inputs;
const hex = name => Buffer.from(input[name], 'hex');
const key = Buffer.from(input.key_utf8, 'utf8');
const deviceId = hex('device_id_hex');
const sessionId = hex('session_id_hex');
const c5Nonce1 = hex('c5_nonce_1_hex');
const pcNonce1 = hex('pc_nonce_1_hex');
const c5Nonce2 = hex('c5_nonce_2_hex');
const pcNonce2 = hex('pc_nonce_2_hex');
const c5Nonce3 = hex('c5_nonce_3_hex');
const pcNonce3 = hex('pc_nonce_3_hex');
const conn1 = u32(input.conn_id_1);
const conn2 = u32(input.conn_id_2);

const sessionKey = hmac(key, Buffer.from('FV2SK'), deviceId, sessionId);
const connKey1 = hmac(sessionKey, Buffer.from('FV2CK'), c5Nonce1, pcNonce1);
const connKey2 = hmac(sessionKey, Buffer.from('FV2CK'), c5Nonce2, pcNonce2);
const dataKey2 = hmac(connKey2, LABEL_DATA).subarray(0, 16);

const m1 = { key: connKey1, label: LABEL_MESSAGE };
const m2 = { key: connKey2, label: LABEL_MESSAGE };
const handshakeBody = (c5Nonce, pcNonce, session, pcName = input.pc_name) => Buffer.concat([
  deviceId, c5Nonce, pcNonce, session, u16(input.data_port), str(pcName)
]);
const discoveryBody = c5Nonce => Buffer.concat([deviceId, c5Nonce, Buffer.from([0]), str(input.c5_name)]);
const acceptBody = (conn, dataFlags) => Buffer.concat([
  Buffer.from([1, 0]), sessionId, conn, Buffer.from([dataFlags]), str('')
]);
const nackBody = (conn, requestType, reason, detail, text) => Buffer.concat([
  conn, Buffer.from([requestType, reason, detail]), str(text)
]);

// Camera 2: manual exposure of 8 ms at gain 2x; the sensor rounds the exposure to whole rows.
const configureEntries = [entry(0x16, 2, 0), entry(0x18, 2, 8000), entry(0x19, 2, 32)];
const appliedEntries = [entry(0x16, 2, 0), entry(0x18, 2, 7963), entry(0x19, 2, 32)];

// A 300-byte C5 warning: two LOG parts of 242 and 58 bytes.
const longLine = Array.from({ length: 300 }, (_, index) => String.fromCharCode(0x41 + index % 26)).join('');
// Recording of boot 12, cut down to one LINE record: enough to fix the chunk layout.
const recordedLine = lineRecord(4567, 0, 1, 0, 'wifi: beacon timeout');

// [name, bytes, description], in file order.
const messageList = [
  ['discovery_1', packet(TYPE.DISCOVERY, 0, 1, 7, discoveryBody(c5Nonce1)),
    'DISCOVERY txid 7, active 0, name facial-c5, c5_nonce_1'],
  ['probe_any', packet(TYPE.PROBE, 0, 1, 1, Buffer.alloc(8)),
    'PROBE txid 1 with an all-zero device filter'],
  ['handshake_key_request',
    packet(TYPE.HANDSHAKE, 0, 1, 1, handshakeBody(c5Nonce1, pcNonce1, Buffer.alloc(8)),
      { key, label: LABEL_HANDSHAKE }),
    'key-mode HANDSHAKE, txid 1, attempt 1, no ENCRYPT_DATA; trailer keyed by the device key'],
  ['handshake_key_accept', packet(TYPE.HANDSHAKE, RESPONSE, 1, 1, acceptBody(conn1, 0), m1),
    'accepted HANDSHAKE response issuing session_id and conn_id_1, data_flags 0; trailer keyed by conn_key_1'],
  ['handshake_reject_bad_proof',
    packet(TYPE.HANDSHAKE, RESPONSE | NACK, 1, 1,
      Buffer.concat([Buffer.from([0, 1]), Buffer.alloc(8), u32(0), Buffer.from([0]), str('bad proof')]), 'zero'),
    'rejected HANDSHAKE response, reason BAD_PROOF, zero trailer'],
  ['ping_1', packet(TYPE.PING, 0, 1, 2, conn1, m1), 'PING txid 2 on connection 1'],
  ['pong_1', packet(TYPE.PING, RESPONSE, 1, 2, Buffer.concat([conn1, Buffer.from([0]), u16(0)]), m1),
    'PONG txid 2, capture STOPPED, epoch 0'],
  ['start_1', packet(TYPE.START_CAPTURE, 0, 1, 3, conn1, m1), 'START_CAPTURE txid 3, attempt 1'],
  ['start_1_retransmit', packet(TYPE.START_CAPTURE, 0, 2, 3, conn1, m1),
    'START_CAPTURE txid 3, attempt 2 (same txid, new trailer)'],
  ['epoch_started_1',
    packet(TYPE.EPOCH_STARTED, RESPONSE, 1, 3, Buffer.concat([conn1, Buffer.from([TYPE.START_CAPTURE]), u16(0x1234)]),
      m1),
    'EPOCH_STARTED txid 3 for START_CAPTURE, epoch 0x1234'],
  ['configure_1', packet(TYPE.CONFIGURE_CAPTURE, 0, 1, 4, configureBody(conn1, OP.SET, configureEntries), m1),
    'CONFIGURE_CAPTURE txid 4, SET camera 2: AEC_ENABLE 0, EXPOSURE_US 8000, GAIN 32'],
  ['ack_configure_1',
    packet(TYPE.ACK, RESPONSE, 1, 4,
      Buffer.concat([conn1, Buffer.from([TYPE.CONFIGURE_CAPTURE, OP.SET, appliedEntries.length]), ...appliedEntries]),
      m1),
    'ACK txid 4 for CONFIGURE_CAPTURE with the applied values (exposure rounded to 98 rows, 7963 us)'],
  ['stop_1', packet(TYPE.STOP_CAPTURE, 0, 1, 5, conn1, m1), 'STOP_CAPTURE txid 5'],
  ['ack_stop_1', packet(TYPE.ACK, RESPONSE, 1, 5, Buffer.concat([conn1, Buffer.from([TYPE.STOP_CAPTURE])]), m1),
    'ACK txid 5 for STOP_CAPTURE'],
  ['configure_device_1',
    packet(TYPE.CONFIGURE_DEVICE, 0, 1, 6, configureBody(conn1, OP.SET, [entry(0x01, 0xff, 0)]), m1),
    'CONFIGURE_DEVICE txid 6, SET DATA_ENCRYPTION 0 without the CONFIRM entry'],
  ['nack_configure_device_1',
    packet(TYPE.NACK, RESPONSE | NACK, 1, 6,
      nackBody(conn1, TYPE.CONFIGURE_DEVICE, REASON.DENIED, 0, 'confirmation required'), m1),
    'NACK txid 6 for CONFIGURE_DEVICE, reason DENIED, detail entry 0'],
  ['log_1',
    packet(TYPE.LOG, 0, 1, 1, logBody(conn1, 1, 2, 0, 123456, 0, 'camera 2 configured'), m1),
    'LOG, C5 txid 1 on connection 1: AG32 info line at 123456 ms, none dropped, single part'],
  ['event_1',
    packet(TYPE.EVENT, 0, 1, 2, Buffer.concat([conn1, Buffer.from([1]), u32(0xdeadbeef), Buffer.from([1])]), m1),
    'EVENT, C5 txid 2 on connection 1: AG32_REBOOTED, boot_id 0xdeadbeef, reset cause pin'],
  ['log_part_0',
    packet(TYPE.LOG, 0, 1, 3,
      logBody(conn1, 0, 1, 0, 200000, PART_MORE | 0, longLine.slice(0, MAX_LOG_PART_BYTES)), m1),
    'LOG, C5 txid 3: part 0 of a 300-byte C5 warning, more follows, 242 text bytes'],
  ['log_part_1',
    packet(TYPE.LOG, 0, 1, 4, logBody(conn1, 0, 1, 0, 200000, 1, longLine.slice(MAX_LOG_PART_BYTES)), m1),
    'LOG, C5 txid 4: part 1, the last, 58 text bytes'],
  ['log_data_1',
    packet(TYPE.LOG_DATA, 0, 1, 5,
      Buffer.concat([conn1, logChunk(AREA.RECORDING, CHUNK_END, 12, 0, recordedLine.length, recordedLine)]), m1),
    'LOG_DATA, C5 txid 5: RECORDING of boot 12, offset 0, the whole 32-byte area (one LINE record), end flag'],
  ['log_read_1',
    packet(TYPE.LOG_READ, 0, 1, 7, Buffer.concat([conn1, Buffer.from([AREA.RECORDING]), u32(12), u32(0)]), m1),
    'LOG_READ txid 7: RECORDING generation 12 from offset 0'],
  ['ack_log_read_1',
    packet(TYPE.ACK, RESPONSE, 1, 7,
      Buffer.concat([conn1, Buffer.from([TYPE.LOG_READ]),
        logChunk(AREA.RECORDING, CHUNK_END, 12, 0, recordedLine.length, recordedLine)]), m1),
    'ACK txid 7 for LOG_READ with the same chunk as log_data_1'],
  ['log_delivered_1',
    packet(TYPE.DEVICE_ACTION, 0, 1, 8,
      Buffer.concat([conn1, Buffer.from([ACTION.LOG_DELIVERED, AREA.RECORDING]), u32(12)]), m1),
    'DEVICE_ACTION txid 8: LOG_DELIVERED for RECORDING generation 12'],
  ['disconnect_1', packet(TYPE.DISCONNECT, 0, 1, 9, conn1, m1), 'DISCONNECT txid 9 on connection 1'],
  ['ack_disconnect_1',
    packet(TYPE.ACK, RESPONSE, 1, 9, Buffer.concat([conn1, Buffer.from([TYPE.DISCONNECT])]), m1),
    'ACK txid 9 for DISCONNECT; the C5 then ends connection 1'],
  ['discovery_2', packet(TYPE.DISCOVERY, 0, 1, 9, discoveryBody(c5Nonce2)),
    'DISCOVERY txid 9, active 0, c5_nonce_2'],
  ['handshake_session_request',
    packet(TYPE.HANDSHAKE, MODE | ENCRYPT_DATA, 1, 1, handshakeBody(c5Nonce2, pcNonce2, sessionId),
      { key: sessionKey, label: LABEL_HANDSHAKE }),
    'session-mode HANDSHAKE (MODE and ENCRYPT_DATA flags), txid 1; trailer keyed by session_key'],
  ['handshake_session_accept', packet(TYPE.HANDSHAKE, RESPONSE, 1, 1, acceptBody(conn2, 1), m2),
    'accepted session-mode response, same session_id, conn_id_2, data_flags 1; trailer keyed by conn_key_2'],
  ['ping_2', packet(TYPE.PING, 0, 1, 2, conn2, m2), 'PING txid 2 on connection 2'],
  ['save_2',
    packet(TYPE.CONFIGURE_CAPTURE, 0, 1, 3, configureBody(conn2, OP.SAVE, [entry(0xff, 2, 0), entry(0x14, 1, 0)]), m2),
    'CONFIGURE_CAPTURE txid 3, SAVE every parameter of camera 2 and the window of camera 1'],
  ['ack_save_2',
    packet(TYPE.ACK, RESPONSE, 1, 3, Buffer.concat([conn2, Buffer.from([TYPE.CONFIGURE_CAPTURE, OP.SAVE, 0])]), m2),
    'ACK txid 3 for the SAVE, count 0'],
  ['handshake_reject_in_use',
    packet(TYPE.HANDSHAKE, RESPONSE | NACK, 1, 1,
      Buffer.concat([Buffer.from([0, REASON.IN_USE]), Buffer.alloc(8), u32(0), Buffer.from([0]), str(input.pc_name)]),
      'zero'),
    'rejected HANDSHAKE response to other-pc while connection 2 is active: reason IN_USE, reason_text is the ' +
      'holder pc_name test-pc, zero trailer'],
  ['handshake_takeover_request',
    packet(TYPE.HANDSHAKE, TAKEOVER, 1, 1, handshakeBody(c5Nonce3, pcNonce3, Buffer.alloc(8), input.other_pc_name),
      { key, label: LABEL_HANDSHAKE }),
    'key-mode HANDSHAKE from other-pc with the TAKEOVER flag, txid 1, after a PROBE for c5_nonce_3 (the IN_USE ' +
      'reject consumed the earlier nonce) and a fresh pc_nonce_3; trailer keyed by the device key'],
  ['event_connection_ending_2',
    packet(TYPE.EVENT, 0, 1, 1,
      Buffer.concat([conn2, Buffer.from([EVENT.CONNECTION_ENDING, ENDING.TAKEN_OVER]), str(input.other_pc_name)]), m2),
    'EVENT, C5 txid 1 on connection 2 (no LOG or LOG_DATA came first): CONNECTION_ENDING, reason TAKEN_OVER, ' +
      'by other-pc']
];
const expected = Object.fromEntries(messageList.map(([name, bytes]) => [name, bytes]));

// The record of golden_vectors.json (payload byte i = i mod 256) encrypted for connection 2:
// flag bit 0 set, bytes 14..1417 under AES-128-CTR with data_key_2.
const rec = recordVectors.record;
const plainRecord = Buffer.concat([
  Buffer.from(rec.header_hex, 'hex'),
  Buffer.from(Array.from({ length: recordVectors.payload_bytes }, (_, index) => index & 0xff))
]);
const encryptedRecord = Buffer.from(plainRecord);
encryptedRecord.writeUInt16LE(0x0001, 6);
aesCtr(dataKey2, rec.stream_id, rec.capture_epoch, rec.sequence, plainRecord.subarray(14)).copy(encryptedRecord, 14);
const encrypted = {
  description: 'golden_vectors.json record encrypted for connection 2 (protocol/v2/DATA_RECORD.md)',
  header_hex: encryptedRecord.subarray(0, 18).toString('hex'),
  first_payload_bytes_hex: encryptedRecord.subarray(18, 50).toString('hex'),
  record_sha256_hex: crypto.createHash('sha256').update(encryptedRecord).digest('hex')
};

if (process.argv.includes('--write')) {
  vectors.derived = {
    session_key_hex: sessionKey.toString('hex'),
    conn_key_1_hex: connKey1.toString('hex'),
    conn_key_2_hex: connKey2.toString('hex'),
    data_key_2_hex: dataKey2.toString('hex')
  };
  vectors.messages = messageList.map(([name, bytes, description]) => ({ name, description, hex: bytes.toString('hex') }));
  vectors.encrypted_record = encrypted;
  fs.writeFileSync(vectorPath, `${JSON.stringify(vectors, null, 2)}\n`);
  console.log(`wrote ${vectorPath}`);
  process.exit(0);
}

assert.equal(sessionKey.toString('hex'), vectors.derived.session_key_hex);
assert.equal(connKey1.toString('hex'), vectors.derived.conn_key_1_hex);
assert.equal(connKey2.toString('hex'), vectors.derived.conn_key_2_hex);
assert.equal(dataKey2.toString('hex'), vectors.derived.data_key_2_hex);

const golden = {};
for (const message of vectors.messages) golden[message.name] = Buffer.from(message.hex, 'hex');
assert.deepEqual(Object.keys(golden).sort(), Object.keys(expected).sort());
for (const [name, bytes] of Object.entries(expected)) {
  assert.equal(golden[name].toString('hex'), bytes.toString('hex'), name);
}
for (const field of ['header_hex', 'first_payload_bytes_hex', 'record_sha256_hex']) {
  assert.equal(vectors.encrypted_record[field], encrypted[field], `encrypted_record.${field}`);
}

// Trailers verify only under the right key and label.
assert(verify(golden.handshake_key_request, key, LABEL_HANDSHAKE));
assert(!verify(golden.handshake_key_request, Buffer.from('FV2TESTKEYABCDEFGHJKMNPQRT'), LABEL_HANDSHAKE),
  'a wrong device key must fail');
assert(verify(golden.handshake_session_request, sessionKey, LABEL_HANDSHAKE));
assert(!verify(golden.handshake_session_request, key, LABEL_HANDSHAKE), 'session mode is not signed by the key');
for (const name of ['handshake_key_accept', 'ping_1', 'pong_1', 'start_1', 'start_1_retransmit', 'epoch_started_1',
  'configure_1', 'ack_configure_1', 'stop_1', 'ack_stop_1', 'configure_device_1', 'nack_configure_device_1',
  'log_1', 'event_1', 'log_part_0', 'log_part_1', 'log_data_1', 'log_read_1', 'ack_log_read_1', 'log_delivered_1',
  'disconnect_1', 'ack_disconnect_1']) {
  assert(verify(golden[name], connKey1, LABEL_MESSAGE), name);
  assert(!verify(golden[name], connKey2, LABEL_MESSAGE), `${name} must not verify on connection 2`);
  assert(!verify(golden[name], connKey1, LABEL_HANDSHAKE), `${name} must not verify as a handshake`);
}
assert(verify(golden.handshake_session_accept, connKey2, LABEL_MESSAGE));
assert(verify(golden.ping_2, connKey2, LABEL_MESSAGE));
assert(verify(golden.save_2, connKey2, LABEL_MESSAGE));
assert(verify(golden.ack_save_2, connKey2, LABEL_MESSAGE));
assert(!verify(golden.handshake_reject_bad_proof, connKey1, LABEL_MESSAGE), 'rejects are unauthenticated');
assert.notEqual(golden.start_1.toString('hex'), golden.start_1_retransmit.toString('hex'));
assert(verify(golden.event_connection_ending_2, connKey2, LABEL_MESSAGE));
assert(!verify(golden.event_connection_ending_2, connKey1, LABEL_MESSAGE),
  'the ending notice uses the key of the connection it ends');
assert(verify(golden.handshake_takeover_request, key, LABEL_HANDSHAKE));
assert.equal(golden.handshake_takeover_request[4], TAKEOVER);
assert(!verify(golden.handshake_reject_in_use, connKey2, LABEL_MESSAGE), 'rejects are unauthenticated');

// An IN_USE reject names the holder in reason_text.
const inUse = split(golden.handshake_reject_in_use).body;
assert.equal(inUse[1], REASON.IN_USE);
assert.equal(inUse.subarray(16, 16 + inUse[15]).toString('utf8'), input.pc_name);

// Every header or body byte is covered by the trailer.
for (let offset = 0; offset < golden.ping_1.length - TRAILER_BYTES; offset += 1) {
  const tampered = Buffer.from(golden.ping_1);
  tampered[offset] ^= 0x01;
  assert(!verify(tampered, connKey1, LABEL_MESSAGE), `tamper at ${offset}`);
}

// The data_flags byte of an accepted handshake is authenticated: stripping it fails.
const stripped = Buffer.from(golden.handshake_session_accept);
stripped[HEADER_BYTES + 14] = 0;
assert(!verify(stripped, connKey2, LABEL_MESSAGE), 'data_flags must be covered by the trailer');

// Framing: truncated trailer, wrong version and nonzero reserved flags are rejected.
assert.equal(split(golden.ping_1.subarray(0, golden.ping_1.length - 1)), null);
const wrongVersion = Buffer.from(golden.ping_1);
wrongVersion[2] = 1;
assert.equal(split(wrongVersion), null);
const reservedFlag = Buffer.from(golden.ping_1);
reservedFlag[4] = 0x20;
assert.equal(split(reservedFlag), null);

// The largest body fits; one byte more is rejected.
assert.doesNotThrow(() => packet(TYPE.LOG, 0, 1, 3, Buffer.alloc(MAX_BODY_BYTES), m1));
assert.throws(() => packet(TYPE.LOG, 0, 1, 3, Buffer.alloc(MAX_BODY_BYTES + 1), m1));

// A full LOG part, a full LOG_DATA chunk and a full LOG_READ reply fill the body exactly.
assert.equal(logBody(conn1, 0, 1, 0, 0, 0, 'x'.repeat(MAX_LOG_PART_BYTES)).length, MAX_BODY_BYTES);
assert.equal(Buffer.concat([conn1, Buffer.from([TYPE.LOG_READ]),
  logChunk(0, 0, 0, 0, 0, Buffer.alloc(MAX_CHUNK_DATA_BYTES))]).length, MAX_BODY_BYTES);
assert(Buffer.concat([conn1, logChunk(0, 0, 0, 0, 0, Buffer.alloc(MAX_CHUNK_DATA_BYTES))]).length <= MAX_BODY_BYTES);

// The two parts join back into the line.
const joined = [golden.log_part_0, golden.log_part_1].map(datagram => {
  const body = split(datagram).body;
  return body.subarray(14, 14 + body[13]);
});
assert.equal(Buffer.concat(joined).toString('utf8'), longLine);
assert.equal(split(golden.log_part_0).body[12], PART_MORE);
assert.equal(split(golden.log_part_1).body[12], 1);

// Discovery and probe carry no trailer: length is exactly header plus body.
assert.equal(golden.discovery_1.length, HEADER_BYTES + golden.discovery_1.readUInt16LE(10));
assert.equal(golden.probe_any.length, HEADER_BYTES + 8);

// Encrypted record: decrypting bytes 14..1417 and clearing flag bit 0 restores the record
// and its CRC; connection 1's data key does not decrypt it.
const decrypted = Buffer.from(encryptedRecord);
assert.equal(decrypted.readUInt16LE(6), 0x0001);
aesCtr(dataKey2, rec.stream_id, rec.capture_epoch, rec.sequence, encryptedRecord.subarray(14)).copy(decrypted, 14);
decrypted.writeUInt16LE(0, 6);
assert.deepEqual(decrypted, plainRecord);
assert.equal(decrypted.readUInt32LE(14), crc32Ieee(Buffer.concat([decrypted.subarray(0, 14), decrypted.subarray(18)])));
const wrongKey = hmac(connKey1, LABEL_DATA).subarray(0, 16);
const wrong = aesCtr(wrongKey, rec.stream_id, rec.capture_epoch, rec.sequence, encryptedRecord.subarray(14));
assert.notDeepEqual(wrong, plainRecord.subarray(14));
// The 1,404 encrypted bytes use keystream blocks 0 to 87.
assert.equal(Math.ceil((plainRecord.length - 14) / 16) - 1, 87);

// Replay window.
const window = new ReplayWindow();
assert.equal(window.check(0), 'drop');
assert.equal(window.check(1), 'new');
assert.equal(window.check(3), 'new');
assert.equal(window.check(3), 'duplicate');
assert.equal(window.check(2), 'new', 'an unseen txid inside the window is accepted');
assert.equal(window.check(2), 'duplicate');
assert.equal(window.check(70), 'new');
assert.equal(window.check(7), 'new', 'txid 7 is the oldest slot of a window ending at 70');
assert.equal(window.check(6), 'drop', 'txid 6 is older than the window');
assert.equal(window.check(70), 'duplicate');
assert.equal(window.check(200), 'new');
assert.equal(window.check(137), 'new');
assert.equal(window.check(136), 'drop');

console.log('control v2 vectors: pass');
