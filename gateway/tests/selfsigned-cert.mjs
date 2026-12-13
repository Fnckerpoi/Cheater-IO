// Dependency-free self-signed X.509 test certificate generator (RSA + SHA-256).
// Produces a throwaway cert/key per run for the TLS fingerprint fixture; no committed secret.
import crypto from 'node:crypto';

function len(n) { if (n < 128) return Buffer.from([n]); const b = []; let x = n; while (x > 0) { b.unshift(x & 0xff); x >>= 8; } return Buffer.from([0x80 | b.length, ...b]); }
function tlv(tag, content) { return Buffer.concat([Buffer.from([tag]), len(content.length), content]); }
function seq(...parts) { return tlv(0x30, Buffer.concat(parts)); }
function set(...parts) { return tlv(0x31, Buffer.concat(parts)); }
function int(buf) { let b = buf; if (b[0] & 0x80) b = Buffer.concat([Buffer.from([0]), b]); return tlv(0x02, b); }
function oid(s) { const p = s.split('.').map(Number); const body = [40 * p[0] + p[1]]; for (let i = 2; i < p.length; i++) { let v = p[i]; const stack = [v & 0x7f]; v >>= 7; while (v > 0) { stack.unshift((v & 0x7f) | 0x80); v >>= 7; } body.push(...stack); } return tlv(0x06, Buffer.from(body)); }
function bitstr(buf) { return tlv(0x03, Buffer.concat([Buffer.from([0]), buf])); }
function utf8(s) { return tlv(0x0c, Buffer.from(s, 'utf8')); }
function utc(d) { const p = (n) => String(n).padStart(2, '0'); const s = p(d.getUTCFullYear() % 100) + p(d.getUTCMonth() + 1) + p(d.getUTCDate()) + p(d.getUTCHours()) + p(d.getUTCMinutes()) + p(d.getUTCSeconds()) + 'Z'; return tlv(0x17, Buffer.from(s, 'ascii')); }
function name(cn) { return seq(set(seq(oid('2.5.4.3'), utf8(cn)))); }

export function selfSignedCert(cn = 'cheater-gw-test') {
  const { publicKey, privateKey } = crypto.generateKeyPairSync('rsa', { modulusLength: 2048, publicKeyEncoding: { type: 'spki', format: 'der' }, privateKeyEncoding: { type: 'pkcs8', format: 'pem' } });
  const sigAlg = seq(oid('1.2.840.113549.1.1.11'), tlv(0x05, Buffer.alloc(0))); // sha256WithRSAEncryption + NULL
  const version = tlv(0xa0, int(Buffer.from([2]))); // [0] EXPLICIT v3
  const serial = int(crypto.randomBytes(8).map((b, i) => (i === 0 ? b & 0x7f : b)));
  const now = Date.now();
  const validity = seq(utc(new Date(now - 86400000)), utc(new Date(now + 365 * 86400000)));
  const nm = name(cn);
  const tbs = seq(version, serial, sigAlg, nm, validity, nm, publicKey);
  const sig = crypto.sign('sha256', tbs, privateKey);
  const der = seq(tbs, sigAlg, bitstr(sig));
  const b64 = der.toString('base64').replace(/(.{64})/g, '$1\n');
  const certPem = '-----BEGIN CERTIFICATE-----\n' + b64 + '\n-----END CERTIFICATE-----\n';
  return { certPem, keyPem: privateKey, der };
}