// Generate additional 224x224 8-bit grayscale PGM/hex fixtures from the
// natural images already checked into testdata.  Every output is a crop or
// resize of a real source image; no synthetic pixels are introduced.
const fs = require('fs');
const path = require('path');
const sharp = require('sharp');

const root = path.resolve(__dirname, '../../../testdata');
const outDir = path.join(root, 'pgm');

// Coordinates are in the source image.  Square crops preserve facial detail
// while giving the codec several different spatial statistics to measure.
const jobs = [
  { name: 'portrait_hair', source: 'portrait.jpg', left: 0, top: 0, size: 1600 },
  { name: 'portrait_face', source: 'portrait.jpg', left: 160, top: 230, size: 1600 },
  { name: 'portrait_eyes', source: 'portrait.jpg', left: 300, top: 470, size: 900 },
  { name: 'portrait_left', source: 'portrait.jpg', left: 0, top: 500, size: 1100 },
  { name: 'portrait_right', source: 'portrait.jpg', left: 820, top: 500, size: 1100 },
  { name: 'portrait_mouth', source: 'portrait.jpg', left: 430, top: 900, size: 850 },
  { name: 'ir_full', source: 'ir_face.jpg', left: 80, top: 0, size: 480 },
  { name: 'ir_left', source: 'ir_face.jpg', left: 0, top: 0, size: 400 },
  { name: 'ir_right', source: 'ir_face.jpg', left: 240, top: 0, size: 400 },
  { name: 'ir_upper', source: 'ir_face.jpg', left: 80, top: 0, size: 400 },
  { name: 'ir_lower', source: 'ir_face.jpg', left: 80, top: 80, size: 400 },
];

function writePgm(file, pixels) {
  const header = Buffer.from('P5\n224 224\n255\n', 'ascii');
  fs.writeFileSync(file, Buffer.concat([header, pixels]));
}

async function main() {
  fs.mkdirSync(outDir, { recursive: true });
  for (const job of jobs) {
    const source = path.join(root, job.source);
    const { data, info } = await sharp(source)
      .extract({ left: job.left, top: job.top, width: job.size, height: job.size })
      .resize(224, 224, { fit: 'fill' })
      .grayscale()
      .raw()
      .toBuffer({ resolveWithObject: true });
    if (info.width !== 224 || info.height !== 224 || info.channels !== 1)
      throw new Error(`${job.name}: unexpected output ${JSON.stringify(info)}`);
    const stem = path.join(outDir, job.name);
    writePgm(`${stem}.pgm`, data);
    fs.writeFileSync(`${stem}.hex`, Array.from(data, p => p.toString(16).padStart(2, '0')).join('\n') + '\n');
    console.log(`${job.name}: ${job.source} crop ${job.left},${job.top},${job.size}`);
  }
}

main().catch(err => { console.error(err.stack || err); process.exit(1); });
