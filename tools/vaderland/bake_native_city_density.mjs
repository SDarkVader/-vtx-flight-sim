import { readFileSync, writeFileSync } from 'node:fs';
import { crc32, deflateSync } from 'node:zlib';
import { cityDensity } from '../../public/vtx-env/vaderland/city-density.js';

// RGBA stores the Road atmospheric colour in RGB and its façade density in alpha.
// Rows increase northward from y0, so a native sampler uses (east, north) directly.
const [worldPath, outputPath] = process.argv.slice(2);
if (!worldPath || !outputPath) throw new Error('Expected a pinned Vaderland world.json and a PNG output path.');
const world = JSON.parse(readFileSync(worldPath, 'utf8'));
const worldSha = '3333e153ac809f473db60750c57f181207e0378e99e078a872a9a3d854317bed';
if (world.id !== 'vaderland-33' || String(world.version) !== '33.1' || world.displayed_world_sha256 !== worldSha) {
  throw new Error('Expected the reviewed Vaderland 33.1 survey.');
}
const { level, nx, ny, bounds } = cityDensity(world);
const stride = 1 + nx * 4;
const rows = new Uint8ClampedArray(ny * stride);

for (let row = 0; row < ny; row++) {
  for (let column = 0; column < nx; column++) {
    const density = level[row * nx + column];
    const coreWeight = Math.min(1, Math.max(0, (density - 0.72) / (0.97 - 0.72)));
    const core = coreWeight * coreWeight * (3 - 2 * coreWeight);
    const warm = density ** 1.5 * 0.85;
    const east = bounds.x0 + (column + 0.5) * bounds.cell;
    const north = bounds.y0 + (row + 0.5) * bounds.cell;
    const parallax = Math.exp(-((east - 90) ** 2 + (north - 2383) ** 2) / (2 * 260 ** 2));
    const at = row * stride + 1 + column * 4;
    // These are the surveyed atmospheric colour weights in Road's atmosphere.js.
    rows[at] = (warm + core * 0.30 + parallax * 0.04) * 255;
    rows[at + 1] = (warm * 0.50 + core * 0.27 + parallax * 0.10) * 255;
    rows[at + 2] = (warm * 0.18 + core * 0.24 + parallax * 0.14) * 255;
    rows[at + 3] = Math.round(Math.min(1, density) * 255);
  }
}

function chunk(type, bytes) {
  const container = Buffer.alloc(12 + bytes.length);
  container.writeUInt32BE(bytes.length);
  container.write(type, 4, 'ascii');
  bytes.copy(container, 8);
  container.writeUInt32BE(crc32(container.subarray(4, 8 + bytes.length)), 8 + bytes.length);
  return container;
}

const header = Buffer.alloc(13);
header.writeUInt32BE(nx);
header.writeUInt32BE(ny, 4);
header[8] = 8; // Bits per channel.
header[9] = 6; // RGBA.
writeFileSync(outputPath, Buffer.concat([
  Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]),
  chunk('IHDR', header), chunk('IDAT', deflateSync(rows)), chunk('IEND', Buffer.alloc(0)),
]));
