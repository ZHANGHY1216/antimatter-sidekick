const fs = require('fs');
const path = require('path');
const asarPath = process.argv[2];
const outRoot = process.argv[3];

function readHeader(p) {
  const fd = fs.openSync(p, 'r');
  const b = Buffer.alloc(8);
  fs.readSync(fd, b, 0, 8, 0);
  const size = b.readUInt32LE(4);
  const hb = Buffer.alloc(size);
  fs.readSync(fd, hb, 0, size, 8);
  fs.closeSync(fd);
  const len = hb.readUInt32LE(4);
  const json = hb.subarray(8, 8 + len).toString('utf8');
  return { header: JSON.parse(json), dataOffset: 8 + size };
}

const { header, dataOffset } = readHeader(asarPath);
const fd = fs.openSync(asarPath, 'r');
let files = 0, bytes = 0;

function walk(node, rel) {
  for (const [name, child] of Object.entries(node.files || {})) {
    const p = rel ? rel + '/' + name : name;
    if (child.files) { walk(child, p); continue; }
    if (child.unpacked) continue; // stays in app.asar.unpacked
    const out = path.join(outRoot, p);
    fs.mkdirSync(path.dirname(out), { recursive: true });
    const buf = Buffer.alloc(child.size);
    if (child.size > 0) fs.readSync(fd, buf, 0, child.size, dataOffset + parseInt(child.offset, 10));
    fs.writeFileSync(out, buf);
    files++; bytes += child.size;
  }
}
walk(header, '');
fs.closeSync(fd);
console.log('extracted', files, 'files,', (bytes / 1048576).toFixed(1), 'MB to', outRoot);
