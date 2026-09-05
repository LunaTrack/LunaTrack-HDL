// Compare the packed stream captured from RTL with codec_reference.js output.
const fs = require('fs');

const rtlFile = process.argv[2];
const refFile = process.argv[3];
if (!rtlFile || !refFile) {
  console.error('usage: node compare_stream.js <rtl.txt> <reference.json>');
  process.exit(2);
}

const rtl = fs.readFileSync(rtlFile, 'utf8').trim().split(/\r?\n/)
  .filter(Boolean).map((line, i) => {
    const m = line.trim().match(/^([0-9a-fA-F]{1,4})\s+([01])$/);
    if (!m) throw new Error(`${rtlFile}:${i + 1}: malformed packed word`);
    return { data: parseInt(m[1], 16), frame_end: m[2] === '1' };
  });
const ref = JSON.parse(fs.readFileSync(refFile, 'utf8')).packed;

if (rtl.length !== ref.length) {
  console.error(`length mismatch: RTL ${rtl.length}, reference ${ref.length}`);
  process.exit(1);
}
for (let i = 0; i < ref.length; i++) {
  if (rtl[i].data !== ref[i].data || rtl[i].frame_end !== ref[i].frame_end) {
    console.error(`word ${i} mismatch: RTL ${rtl[i].data.toString(16).padStart(4, '0')}/${+rtl[i].frame_end}, ` +
      `reference ${ref[i].data.toString(16).padStart(4, '0')}/${+ref[i].frame_end}`);
    process.exit(1);
  }
}
console.log(`STREAM PASS: ${rtl.length} packed words identical`);
