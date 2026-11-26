const routePriority = new Map([
  ['cycleway', 0], ['lane', 1], ['local', 2], ['street', 3], ['arterial', 4], ['boulevard', 5],
]);
const cellSize = 64;
const tolerance = 1e-6;
const meridian = { minX: -3600, minY: 500, maxX: 3300, maxY: 6200 };
const insideMeridian = ({ x, y }) => x >= meridian.minX && x <= meridian.maxX && y >= meridian.minY && y <= meridian.maxY;

export function mitredRoadEdges(points, width, offset, road) {
  const normals = points.slice(1).map(([x, y], i) => {
    const dx = x - points[i][0], dy = y - points[i][1], length = Math.hypot(dx, dy);
    return [-dy / length, dx / length];
  });
  const last = normals.length - 1;
  const closed = road.kind !== 'marina-link' && points[0][0] === points.at(-1)[0] && points[0][1] === points.at(-1)[1];
  return points.map(([x, y], i) => {
    const a = normals[i > 0 ? i - 1 : closed ? last : 0], b = normals[i <= last ? i : closed ? 0 : last];
    const denominator = 1 + a[0] * b[0] + a[1] * b[1];
    return [-1, 1].map(side => {
      const turn = (offset + side * width * .5) / denominator;
      return { x: x + (a[0] + b[0]) * turn, y: y + (a[1] + b[1]) * turn, a: [] };
    });
  });
}

function bounds(polygon) {
  const x = polygon.map(point => point.x), y = polygon.map(point => point.y);
  return [Math.min(...x), Math.min(...y), Math.max(...x), Math.max(...y)];
}

function doubleArea(polygon) {
  if (polygon.length < 3) return 0;
  const origin = polygon[0];
  let area = 0;
  for (let i = 2; i < polygon.length; i++) {
    const a = polygon[i - 1], b = polygon[i];
    area += (a.x - origin.x) * (b.y - origin.y) - (a.y - origin.y) * (b.x - origin.x);
  }
  return area;
}

function sectionPairs(road) {
  const { points, width_m: width } = road;
  if (road.mitre) {
    const edges = mitredRoadEdges(points, width, 0, road);
    return edges.slice(1).map((edge, i) => [edges[i], edge]);
  }
  return points.slice(1).map(([x, y], i) => {
    const [ax, ay] = points[i], dx = x - ax, dy = y - ay, length = Math.hypot(dx, dy);
    const nx = -dy / length * width / 2, ny = dx / length * width / 2;
    return [[ax, ay], [x, y]].map(([px, py]) => [-1, 1].map(side => ({ x: px + side * nx, y: py + side * ny })));
  });
}

function clipEdges(polygon, area) {
  const sign = Math.sign(area);
  return polygon.map((start, i) => {
    const end = polygon[(i + 1) % polygon.length];
    const dx = end.x - start.x, dy = end.y - start.y, length = Math.hypot(dx, dy);
    return { start, nx: -dy / length * sign, ny: dx / length * sign };
  });
}

// Return the convex pieces outside an overlapping footprint, with the original object for a miss.
function subtractFootprint(polygon, edges) {
  let inside = polygon;
  const parts = [];
  for (const { start, nx, ny } of edges) {
    const inward = [], outward = [];
    let previous = inside.at(-1);
    let last = (previous.x - start.x) * nx + (previous.y - start.y) * ny;
    for (const point of inside) {
      const distance = (point.x - start.x) * nx + (point.y - start.y) * ny;
      if ((last > tolerance && distance < -tolerance) || (last < -tolerance && distance > tolerance)) {
        const fraction = last / (last - distance);
        const crossing = { x: previous.x + (point.x - previous.x) * fraction, y: previous.y + (point.y - previous.y) * fraction, a: [] };
        inward.push(crossing);
        outward.push(crossing);
      }
      if (distance >= -tolerance) inward.push(point);
      if (distance <= tolerance) outward.push(point);
      previous = point;
      last = distance;
    }
    if (Math.abs(doubleArea(inward)) <= tolerance) return [polygon];
    if (Math.abs(doubleArea(outward)) > tolerance) parts.push(outward);
    inside = inward;
  }
  return parts;
}

function* cellsFor([x0, y0, x1, y1]) {
  for (let row = Math.floor(y0 / cellSize); row <= Math.floor(y1 / cellSize); row++) {
    for (let col = Math.floor(x0 / cellSize); col <= Math.floor(x1 / cellSize); col++) yield `${col}/${row}`;
  }
}

export function cityRoadJunctions(roads) {
  const candidates = roads.filter(road => road.deck_z_m === undefined && road.width_m > 0 &&
    road.points.length > 1 && routePriority.has(road.kind));
  candidates.sort((a, b) => routePriority.get(b.kind) - routePriority.get(a.kind) || b.width_m - a.width_m);
  const ranks = new Map(candidates.map((road, i) => [road, i]));
  const buckets = new Map();
  for (const road of candidates) {
    for (const [[left, right], [nextLeft, nextRight]] of sectionPairs(road)) {
      // These are the same two triangles emitted for this section by roadPaint.
      for (const face of [[left, nextLeft, right], [nextLeft, nextRight, right]]) {
        const area = doubleArea(face);
        if (!Number.isFinite(area) || Math.abs(area) <= tolerance) continue;
        const box = bounds(face);
        if (box[2] < meridian.minX || box[3] < meridian.minY || box[0] > meridian.maxX || box[1] > meridian.maxY) continue;
        const entry = { road, box, edges: clipEdges(face, area) };
        for (const key of cellsFor(box)) {
          if (!buckets.has(key)) buckets.set(key, []);
          buckets.get(key).push(entry);
        }
      }
    }
  }
  return {
    has: road => ranks.has(road),
    covers: (road, from, to) => ranks.has(road) && from.every(insideMeridian) && to.every(insideMeridian),
    clip(road, triangles, isPavement) {
      const rank = ranks.get(road), box = bounds(triangles.flat());
      const nearby = new Set([...cellsFor(box)].flatMap(key => buckets.get(key) ?? []));
      let pieces = triangles;
      for (const entry of nearby) {
        if (entry.road === road || (isPavement && ranks.get(entry.road) >= rank)) continue;
        const [x0, y0, x1, y1] = entry.box;
        if (x0 >= box[2] || y0 >= box[3] || x1 <= box[0] || y1 <= box[1]) continue;
        pieces = pieces.flatMap(polygon => subtractFootprint(polygon, entry.edges));
        if (!pieces.length) break;
      }
      return pieces.flatMap(face => face.slice(2).map((point, i) => [face[0], face[i + 1], point]));
    },
  };
}
