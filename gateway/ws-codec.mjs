// Minimal RFC6455 frame codec (dependency-free). Server frames unmasked; client frames masked.
import crypto from 'node:crypto';
const GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';
export function acceptKey(key) { return crypto.createHash('sha1').update(key + GUID).digest('base64'); }
export function encodeFrame(opcode, payload, mask = false) {
  const data = Buffer.isBuffer(payload) ? payload : Buffer.from(payload);
  const len = data.length;
  let header;
  if (len < 126) { header = Buffer.alloc(2); header[1] = len; }
  else if (len < 65536) { header = Buffer.alloc(4); header[1] = 126; header.writeUInt16BE(len, 2); }
  else { header = Buffer.alloc(10); header[1] = 127; header.writeBigUInt64BE(BigInt(len), 2); }
  header[0] = 0x80 | opcode;
  if (mask) {
    header[1] |= 0x80;
    const mk = crypto.randomBytes(4);
    const masked = Buffer.alloc(len);
    for (let i = 0; i < len; i++) masked[i] = data[i] ^ mk[i % 4];
    return Buffer.concat([header, mk, masked]);
  }
  return Buffer.concat([header, data]);
}
export class WSDecoder {
  constructor(maxBytes) { this.buf = Buffer.alloc(0); this.maxBytes = maxBytes; }
  push(chunk) {
    this.buf = Buffer.concat([this.buf, chunk]);
    const frames = [];
    for (;;) { const f = this._tryFrame(); if (!f) break; frames.push(f); }
    return frames;
  }
  _tryFrame() {
    const b = this.buf;
    if (b.length < 2) return null;
    const fin = (b[0] & 0x80) !== 0;
    const opcode = b[0] & 0x0f;
    const masked = (b[1] & 0x80) !== 0;
    let len = b[1] & 0x7f;
    let off = 2;
    if (len === 126) { if (b.length < 4) return null; len = b.readUInt16BE(2); off = 4; }
    else if (len === 127) { if (b.length < 10) return null; len = Number(b.readBigUInt64BE(2)); off = 10; }
    if (len > this.maxBytes) { const e = new Error('FRAME_TOO_LARGE'); e.code = 'FRAME_TOO_LARGE'; throw e; }
    let mk = null;
    if (masked) { if (b.length < off + 4) return null; mk = b.subarray(off, off + 4); off += 4; }
    if (b.length < off + len) return null;
    let payload = b.subarray(off, off + len);
    if (masked) { const u = Buffer.alloc(len); for (let i = 0; i < len; i++) u[i] = payload[i] ^ mk[i % 4]; payload = u; }
    this.buf = b.subarray(off + len);
    return { fin, opcode, payload, masked, reserved: b[0] & 0x70 };
  }
}
