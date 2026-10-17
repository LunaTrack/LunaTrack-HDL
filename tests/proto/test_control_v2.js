'use strict';

// Rebuilds every control v2 golden vector from its inputs (protocol/v2/CONTROL_UDP.md)
// and checks verification, tamper rejection and the txid replay window.

const assert = require('assert');
const crypto = require('crypto');
const vectors = require('../../protocol/v2/control_golden_vectors.json');

const MAGIC = 0xc543;
const VERSION = 2;
const HEADER_BYTES = 12;
const TRAILER_BYTES = 16;
const MAX_BODY_BYTES = 96;
const RESPONSE = 0x01;
const NACK = 0x02;
const MODE = 0x04;
const TYPE = {
  STATUS: 0x02, CONFIGURE_CAPTURE: 0x03, START_CAPTURE: 0x04, STOP_CAPTURE: 0x05,
  RESTART_CAPTURE: 0x06, DISCOVERY: 0x20, HANDSHAKE: 0x21, PING: 0x22, PROBE: 0x23,
  ACK: 0x80, NACK: 0x81, EPOCH_STARTED: 0x82
};
const LABEL_HANDSHAKE = Buffer.from('FV2HS');
const LABEL_MESSAGE = Buffer.from('FV2MS');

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
      datagram[5] === 0 || (datagram[4] & ~0x07) !== 0) return null;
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

const input = vectors.inputs;
const hex = name => Buffer.from(input[name], 'hex');
const key = Buffer.from(input.key_utf8, 'utf8');
const deviceId = hex('device_id_hex');
const sessionId = hex('session_id_hex');
const c5Nonce1 = hex('c5_nonce_1_hex');
const pcNonce1 = hex('pc_nonce_1_hex');
const c5Nonce2 = hex('c5_nonce_2_hex');
const pcNonce2 = hex('pc_nonce_2_hex');
const conn1 = u32(input.conn_id_1);
const conn2 = u32(input.conn_id_2);

const sessionKey = hmac(key, Buffer.from('FV2SK'), deviceId, sessionId);
const connKey1 = hmac(sessionKey, Buffer.from('FV2CK'), c5Nonce1, pcNonce1);
const connKey2 = hmac(sessionKey, Buffer.from('FV2CK'), c5Nonce2, pcNonce2);
assert.equal(sessionKey.toString('hex'), vectors.derived.session_key_hex);
assert.equal(connKey1.toString('hex'), vectors.derived.conn_key_1_hex);
assert.equal(connKey2.toString('hex'), vectors.derived.conn_key_2_hex);

const m1 = { key: connKey1, label: LABEL_MESSAGE };
const m2 = { key: connKey2, label: LABEL_MESSAGE };
const handshakeBody = (c5Nonce, pcNonce, session) => Buffer.concat([
  deviceId, c5Nonce, pcNonce, session, u16(input.data_port), str(input.pc_name)
]);
const discoveryBody = c5Nonce => Buffer.concat([deviceId, c5Nonce, Buffer.from([0]), str(input.c5_name)]);
const acceptBody = conn => Buffer.concat([Buffer.from([1, 0]), sessionId, conn, str('')]);

const expected = {
  discovery_1: packet(TYPE.DISCOVERY, 0, 1, 7, discoveryBody(c5Nonce1)),
  probe_any: packet(TYPE.PROBE, 0, 1, 1, Buffer.alloc(8)),
  handshake_key_request: packet(TYPE.HANDSHAKE, 0, 1, 1, handshakeBody(c5Nonce1, pcNonce1, Buffer.alloc(8)),
    { key, label: LABEL_HANDSHAKE }),
  handshake_key_accept: packet(TYPE.HANDSHAKE, RESPONSE, 1, 1, acceptBody(conn1), m1),
  handshake_reject_bad_proof: packet(TYPE.HANDSHAKE, RESPONSE | NACK, 1, 1,
    Buffer.concat([Buffer.from([0, 1]), Buffer.alloc(8), u32(0), str('bad proof')]), 'zero'),
  ping_1: packet(TYPE.PING, 0, 1, 2, conn1, m1),
  pong_1: packet(TYPE.PING, RESPONSE, 1, 2, Buffer.concat([conn1, Buffer.from([0]), u16(0)]), m1),
  start_1: packet(TYPE.START_CAPTURE, 0, 1, 3, conn1, m1),
  start_1_retransmit: packet(TYPE.START_CAPTURE, 0, 2, 3, conn1, m1),
  epoch_started_1: packet(TYPE.EPOCH_STARTED, RESPONSE, 1, 3,
    Buffer.concat([conn1, Buffer.from([TYPE.START_CAPTURE]), u16(0x1234)]), m1),
  configure_1: packet(TYPE.CONFIGURE_CAPTURE, 0, 1, 4, conn1, m1),
  nack_configure_1: packet(TYPE.NACK, RESPONSE | NACK, 1, 4,
    Buffer.concat([conn1, Buffer.from([TYPE.CONFIGURE_CAPTURE, 5]), str('not implemented')]), m1),
  stop_1: packet(TYPE.STOP_CAPTURE, 0, 1, 5, conn1, m1),
  ack_stop_1: packet(TYPE.ACK, RESPONSE, 1, 5, Buffer.concat([conn1, Buffer.from([TYPE.STOP_CAPTURE])]), m1),
  discovery_2: packet(TYPE.DISCOVERY, 0, 1, 9, discoveryBody(c5Nonce2)),
  handshake_session_request: packet(TYPE.HANDSHAKE, MODE, 1, 1, handshakeBody(c5Nonce2, pcNonce2, sessionId),
    { key: sessionKey, label: LABEL_HANDSHAKE }),
  handshake_session_accept: packet(TYPE.HANDSHAKE, RESPONSE, 1, 1, acceptBody(conn2), m2),
  ping_2: packet(TYPE.PING, 0, 1, 2, conn2, m2)
};

const golden = {};
for (const message of vectors.messages) golden[message.name] = Buffer.from(message.hex, 'hex');
assert.deepEqual(Object.keys(golden).sort(), Object.keys(expected).sort());
for (const [name, bytes] of Object.entries(expected)) {
  assert.equal(golden[name].toString('hex'), bytes.toString('hex'), name);
}

// Trailers verify only under the right key and label.
assert(verify(golden.handshake_key_request, key, LABEL_HANDSHAKE));
assert(!verify(golden.handshake_key_request, Buffer.from('FV2TESTKEYABCDEFGHJKMNPQRT'), LABEL_HANDSHAKE),
  'a wrong device key must fail');
assert(verify(golden.handshake_session_request, sessionKey, LABEL_HANDSHAKE));
assert(!verify(golden.handshake_session_request, key, LABEL_HANDSHAKE), 'session mode is not signed by the key');
for (const name of ['handshake_key_accept', 'ping_1', 'pong_1', 'start_1', 'start_1_retransmit',
  'epoch_started_1', 'configure_1', 'nack_configure_1', 'stop_1', 'ack_stop_1']) {
  assert(verify(golden[name], connKey1, LABEL_MESSAGE), name);
  assert(!verify(golden[name], connKey2, LABEL_MESSAGE), `${name} must not verify on connection 2`);
  assert(!verify(golden[name], connKey1, LABEL_HANDSHAKE), `${name} must not verify as a handshake`);
}
assert(verify(golden.handshake_session_accept, connKey2, LABEL_MESSAGE));
assert(verify(golden.ping_2, connKey2, LABEL_MESSAGE));
assert(!verify(golden.handshake_reject_bad_proof, connKey1, LABEL_MESSAGE), 'rejects are unauthenticated');
assert.notEqual(golden.start_1.toString('hex'), golden.start_1_retransmit.toString('hex'));

// Every header or body byte is covered by the trailer.
for (let offset = 0; offset < golden.ping_1.length - TRAILER_BYTES; offset += 1) {
  const tampered = Buffer.from(golden.ping_1);
  tampered[offset] ^= 0x01;
  assert(!verify(tampered, connKey1, LABEL_MESSAGE), `tamper at ${offset}`);
}

// Framing: truncated trailer, wrong version and nonzero reserved flags are rejected.
assert.equal(split(golden.ping_1.subarray(0, golden.ping_1.length - 1)), null);
const wrongVersion = Buffer.from(golden.ping_1);
wrongVersion[2] = 1;
assert.equal(split(wrongVersion), null);
const reservedFlag = Buffer.from(golden.ping_1);
reservedFlag[4] = 0x08;
assert.equal(split(reservedFlag), null);

// Discovery and probe carry no trailer: length is exactly header plus body.
assert.equal(golden.discovery_1.length, HEADER_BYTES + golden.discovery_1.readUInt16LE(10));
assert.equal(golden.probe_any.length, HEADER_BYTES + 8);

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
