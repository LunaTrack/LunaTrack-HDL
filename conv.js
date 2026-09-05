const sharp = require("sharp");
const fs = require("fs");

async function convert(input, output) {
  const { data, info } = await sharp(input)
    .resize({ width: 96, height: 96, fit: "fill" }) // change as needed
    .grayscale()
    .raw()
    .toBuffer({ resolveWithObject: true });

  const hex = Array.from(data)
    .map((pixel) => pixel.toString(16).padStart(2, "0"))
    .join("\n");

  fs.writeFileSync(output, hex + "\n");

  console.log(`Image: ${info.width} x ${info.height}`);
  console.log(`Pixels: ${data.length}`);
  console.log(`Output: ${output}`);
}

const input = process.argv[2] || "input.jpg";
const output = process.argv[3] || "image.hex";

convert(input, output).catch(console.error);
