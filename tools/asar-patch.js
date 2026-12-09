const fs = require('fs');
const path = require('path');

const asarPath = process.argv[2];
const outPath = process.argv[3];
const inject = JSON.parse(process.argv[4] || '{}'); // { "AppFiles/index.html": "/abs/file", "AppFiles/js/zh.js": "/abs/file" }

function readHeader(p) {
  const fd = fs.openSync(p, 'r');
  const b = Buffer.alloc(8);
  fs.readSync(fd, b, 0, 8, 0);
  const size = b.readUInt32LE(4);
  const hb = Buffer.alloc(size);
  fs.readSync(fd, hb, 0, size, 8);
  fs.closeSync(fd);
  const jsonLen = hb.readUInt32LE(4);
  return { header: JSON.parse(hb.subarray(8, 8 + jsonLen).toString('utf8')), dataOffset: 8 + size };
}

const { header, dataOffset } = readHeader(asarPath);
const fd = fs.openSync(asarPath, 'r');

// Build list of (path, node) for normal files
const flat = [];
function walk(node, rel) {
  for (const [name, child] of Object.entries(node.files || {})) {
    const p = rel ? rel + '/' + name : name;
    if (child.files) { walk(child, p); continue; }
    if (child.unpacked) continue;
    flat.push([p, child]);
  }
}
walk(header, '');

const overrides = new Map();
for (const [p, file] of Object.entries(inject)) overrides.set(p, fs.readFileSync(file));

let offset = 0;
const chunks = [];
for (const [p, node] of flat) {
  const buf = overrides.has(p) ? overrides.get(p) : (() => {
    const b = Buffer.alloc(node.size);
    if (node.size > 0) fs.readSync(fd, b, 0, node.size, dataOffset + parseInt(node.offset, 10));
    return b;
  })();
  node.offset = String(offset);
  node.size = buf.length;
  offset += buf.length;
  chunks.push(buf);
  overrides.delete(p);
}
// add new files
for (const [p, buf] of overrides) {
  const parts = p.split('/');
  let node = header;
  for (let i = 0; i < parts.length - 1; i++) {
    const seg = parts[i];
    node.files[seg] = node.files[seg] || { files: {} };
    node = node.files[seg];
  }
  const name = parts[parts.length - 1];
  node.files[name] = { size: buf.length, offset: String(offset) };
  offset += buf.length;
  chunks.push(buf);
}
fs.closeSync(fd);

const json = Buffer.from(JSON.stringify(header));
const payload = Buffer.alloc(8 + json.length);
payload.writeUInt32LE(4 + json.length, 0); // size of remaining payload incl next field
payload.writeUInt32LE(json.length, 4);
json.copy(payload, 8);
const head = Buffer.alloc(8);
head.writeUInt32LE(4, 0);
head.writeUInt32LE(payload.length, 4);

const out = fs.openSync(outPath, 'w');
fs.writeSync(out, Buffer.concat([head, payload]));
for (const c of chunks) fs.writeSync(out, c);
fs.closeSync(out);
console.log('wrote', outPath, 'files', flat.length, 'bytes', offset);
