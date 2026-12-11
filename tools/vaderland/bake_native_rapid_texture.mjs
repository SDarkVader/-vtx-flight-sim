import {readFileSync, writeFileSync} from 'node:fs';
import {deflateSync} from 'node:zlib';
import {rapidSampler} from '../../public/vtx-env/vaderland/lantern-race.js';

// Run with the repository Three.js loader, a pinned world snapshot and an output PNG.
const [worldPath, outputPath] = process.argv.slice(2);
if (!worldPath || !outputPath) throw Error('Expected world.json and output PNG path');
const world = JSON.parse(readFileSync(worldPath, 'utf8'));
const rapid = world.harbour.rapids[0];
const sample = rapidSampler(rapid);
const [loX, loY, spanX, spanY] = [-660, -2310, 420, 700];
const cell = 2;
const width = Math.ceil(spanX / cell);
const height = Math.ceil(spanY / cell);
const stride = width * 4 + 1;

const smooth = (low, high, value) => {
  const f = Math.min(1, Math.max(0, (value - low) / (high - low)));
  return f * f * (3 - 2 * f);
};
const encode = value => Math.round(Math.min(1, Math.max(0, value)) * 255);
const terrainHeight = (x, y) => {
  const heights = world.heights_m;
  const half = world.half_m;
  const count = heights.length;
  const u = (x + half) / (2 * half) * (count - 1);
  const v = (y + half) / (2 * half) * (count - 1);
  const i = Math.floor(u), j = Math.floor(v);
  const a = u - i, b = v - j;
  if (a > b) return (1 - a) * heights[j][i] + (a - b) * heights[j][i + 1] + b * heights[j + 1][i + 1];
  return (1 - b) * heights[j][i] + (b - a) * heights[j + 1][i] + a * heights[j + 1][i + 1];
};

const rows = Buffer.alloc(height * stride);
const rocks = world.obstacles.filter(obstacle => obstacle.id.startsWith('lr-') && obstacle.role === 'rock' && obstacle.rock?.top_m > -0.6);
for (let row = 0; row < height; row++) {
  const y = loY + (row + 0.5) * cell;
  for (let col = 0; col < width; col++) {
    const x = loX + (col + 0.5) * cell;
    const index = row * stride + 1 + col * 4;
    const state = sample(x, y);
    let white = 0;
    if (state) {
      white = smooth(0.16, 0.40, state.eta) * smooth(2.2, 3.4, state.speed)
        + 0.22 * smooth(2.6, 4, state.speed)
        + 1.4 * state.core * state.eddy * state.taper * smooth(1.5, 3, state.u);
      for (const obstacle of rocks) {
        const radius = obstacle.rock.radius_m;
        const dx = x - obstacle.center[0], dy = y - obstacle.center[1];
        if (Math.abs(dx) > radius * 10 || Math.abs(dy) > radius * 10) continue;
        const along = dx * state.tx + dy * state.ty;
        const cross = -dx * state.ty + dy * state.tx;
        const distance = Math.hypot(dx, dy);
        const wake = Math.exp(-((cross / (radius + Math.max(0, along - radius) * .2)) ** 2));
        const speed = smooth(.6, 2.2, state.u * state.taper);
        const contact = Math.exp(-(((distance - radius) / 1.3) ** 2));
        white += speed * (contact * (along < 0.3 * radius ? 1 : 0.35)
          + (along > radius ? 0.5 * Math.exp(-(along - radius) / (5 * radius)) * wake : 0));
      }
    }
    rows[index] = encode(white);
    rows[index + 1] = encode(0.5 + (state?.vx ?? 0) / 32);
    rows[index + 2] = encode(0.5 + (state?.vy ?? 0) / 32);
    rows[index + 3] = encode((world.harbour.waterLevelM - terrainHeight(x, y)) / 8);
  }
}

function chunk(type, bytes) {
  const header = Buffer.alloc(8);
  header.writeUInt32BE(bytes.length);
  header.write(type, 4, 'ascii');
  let crc = 0xffffffff;
  for (const byte of Buffer.concat([header.subarray(4), bytes])) {
    crc ^= byte;
    for (let bit = 0; bit < 8; bit++) crc = (crc >>> 1) ^ ((crc & 1) ? 0xedb88320 : 0);
  }
  const trailer = Buffer.alloc(4);
  trailer.writeUInt32BE((~crc) >>> 0);
  return Buffer.concat([header, bytes, trailer]);
}

const imageHeader = Buffer.alloc(13);
imageHeader.writeUInt32BE(width);
imageHeader.writeUInt32BE(height, 4);
imageHeader[8] = 8;
imageHeader[9] = 6; // RGBA.
writeFileSync(outputPath, Buffer.concat([
  Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]),
  chunk('IHDR', imageHeader), chunk('IDAT', deflateSync(rows)), chunk('IEND', Buffer.alloc(0)),
]));
