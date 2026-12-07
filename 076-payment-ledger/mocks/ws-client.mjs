// A server-side websocket client: the built-in browser WebSocket cannot set
// an Authorization header, and the ?token= path loses the actor before
// canJoin (#114), so the smoke speaks RFC 6455 over http.request with a
// bearer header and parses the unmasked server frames itself.
import http from 'node:http';
import crypto from 'node:crypto';
import fs from 'node:fs';

const port = process.argv[2];
const out = process.argv[3];
const account = process.argv[4];
const token = process.argv[5];
const key = crypto.randomBytes(16).toString('base64');
const path = '/ws?topic=' + encodeURIComponent('account:' + account);

const timer = setTimeout(() => {
  try { fs.writeFileSync(out, 'timeout'); } catch {}
  process.exit(1);
}, 20000);

function handle(message) {
  let m;
  try { m = JSON.parse(message); } catch { return; }
  if (m.type === 'ready') fs.writeFileSync(out, 'ready');
  if (m.type === 'transfer' && m.phase === 'cleared') {
    clearTimeout(timer);
    fs.writeFileSync(out, 'cleared:' + m.transferId);
    process.exit(0);
  }
}

let pending = Buffer.alloc(0);
function readFrames(chunk) {
  pending = Buffer.concat([pending, chunk]);
  while (pending.length >= 2) {
    const opcode = pending[0] & 0x0f;
    let length = pending[1] & 0x7f;
    let offset = 2;
    if (length === 126) {
      if (pending.length < 4) return;
      length = pending.readUInt16BE(2);
      offset = 4;
    } else if (length === 127) {
      if (pending.length < 10) return;
      length = Number(pending.readBigUInt64BE(2));
      offset = 10;
    }
    if (pending.length < offset + length) return;
    const payload = pending.subarray(offset, offset + length);
    pending = pending.subarray(offset + length);
    if (opcode === 1) handle(payload.toString('utf8'));
  }
}

const req = http.request({
  host: '127.0.0.1',
  port: Number(port),
  path,
  headers: {
    Connection: 'Upgrade',
    Upgrade: 'websocket',
    'Sec-WebSocket-Version': '13',
    'Sec-WebSocket-Key': key,
    authorization: 'Bearer ' + token,
  },
});
req.on('upgrade', (res, socket, head) => {
  if (head && head.length > 0) readFrames(head);
  socket.on('data', readFrames);
  socket.on('error', () => { try { fs.writeFileSync(out, 'socket-error'); } catch {} });
});
req.on('response', (res) => {
  try { fs.writeFileSync(out, 'http-' + res.statusCode); } catch {}
  process.exit(1);
});
req.on('error', () => {
  try { fs.writeFileSync(out, 'error'); } catch {}
  process.exit(1);
});
req.end();
