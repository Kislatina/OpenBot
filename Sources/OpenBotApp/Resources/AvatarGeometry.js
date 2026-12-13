// DominikScholz/open-bot-avatar @ e10afe4, core path and validate (MIT, see Avatar-LICENSE.txt).
/**
 * Restricted SVG path geometry: parser, normalizer and flattener.
 *
 * Accepts the path command set M L H V C S Q T A Z (absolute and relative)
 * and nothing else. The parsed result is re-serialized from numbers, so the
 * renderer never echoes model-written text into markup.
 */

const PATH_LIMITS = {
  maxChars: 6000,
  maxSegments: 400,
  maxSubpaths: 16,
  coordMin: -20,
  coordMax: 120,
}         ;

const ARG_COUNT                         = { M: 2, L: 2, H: 1, V: 1, C: 6, S: 4, Q: 4, T: 2, A: 7, Z: 0 };

class PathError extends Error {}

function tokenize(d        )                      {
  if (/[^MmLlHhVvCcSsQqTtAaZz0-9.,eE+\-\s]/.test(d)) {
    const bad = d.match(/[^MmLlHhVvCcSsQqTtAaZz0-9.,eE+\-\s]/) [0];
    throw new PathError(`unsupported character ${JSON.stringify(bad)} (allowed commands: M L H V C S Q T A Z)`);
  }
  const tokens                      = [];
  const re = /([MmLlHhVvCcSsQqTtAaZz])|([+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?)|([\s,]+)/y;
  let i = 0;
  while (i < d.length) {
    re.lastIndex = i;
    const m = re.exec(d);
    if (!m) throw new PathError(`cannot parse path near ${JSON.stringify(d.slice(i, i + 12))}`);
    if (m[1]) tokens.push(m[1]);
    else if (m[2]) tokens.push(Number(m[2]));
    i = re.lastIndex;
  }
  return tokens;
}

/**
 * Parse and convert to absolute M/L/C/Q/A/Z segments. Throws PathError. `bounded` (the default)
 * rejects coordinates far outside the 0..100 viewBox; a mark's outline, drawn about its own centre,
 * is parsed without.
 */
function parsePath(d        , bounded = true)            {
  if (typeof d !== 'string' || d.trim() === '') throw new PathError('path is empty');
  if (d.length > PATH_LIMITS.maxChars) throw new PathError(`path longer than ${PATH_LIMITS.maxChars} characters`);
  const tokens = tokenize(d);
  const out            = [];
  let i = 0;
  let cx = 0, cy = 0, sx = 0, sy = 0;
  let prevC                          = null;
  let prevQ                          = null;
  let cmd = '';
  let subpaths = 0;
  let open = false;

  while (i < tokens.length) {
    const t = tokens[i];
    if (typeof t === 'string') {
      cmd = t;
      i++;
      if (cmd === 'Z' || cmd === 'z') {
        if (!open) throw new PathError('Z without an open subpath');
        out.push({ c: 'Z' });
        cx = sx; cy = sy; prevC = prevQ = null; open = false;
        continue;
      }
    } else if (!cmd) {
      throw new PathError('path must start with M');
    } else if (cmd === 'Z' || cmd === 'z') {
      throw new PathError('numbers after Z');
    }
    const up = cmd.toUpperCase();
    const rel = cmd !== up;
    if (out.length === 0 && up !== 'M') throw new PathError('path must start with M');
    const n = ARG_COUNT[up];
    const args           = [];
    for (let k = 0; k < n; k++) {
      const v = tokens[i + k];
      if (typeof v !== 'number') throw new PathError(`command ${cmd} expects ${n} numbers`);
      if (!Number.isFinite(v)) throw new PathError('non-finite number');
      args.push(v);
    }
    i += n;
    const ox = rel ? cx : 0, oy = rel ? cy : 0;
    let nextC                          = null;
    let nextQ                          = null;
    switch (up) {
      case 'M': {
        if (open) out.push({ c: 'Z' }); // implicit close keeps fill semantics explicit
        cx = args[0] + ox; cy = args[1] + oy; sx = cx; sy = cy;
        out.push({ c: 'M', x: cx, y: cy });
        subpaths++; open = true;
        cmd = rel ? 'l' : 'L'; // subsequent pairs are implicit lineto
        break;
      }
      case 'L': cx = args[0] + ox; cy = args[1] + oy; out.push({ c: 'L', x: cx, y: cy }); break;
      case 'H': cx = args[0] + ox; out.push({ c: 'L', x: cx, y: cy }); break;
      case 'V': cy = args[0] + oy; out.push({ c: 'L', x: cx, y: cy }); break;
      case 'C': {
        const s          = { c: 'C', x1: args[0] + ox, y1: args[1] + oy, x2: args[2] + ox, y2: args[3] + oy, x: args[4] + ox, y: args[5] + oy };
        out.push(s); nextC = [s.x2, s.y2]; cx = s.x; cy = s.y; break;
      }
      case 'S': {
        const x1         = prevC ? 2 * cx - prevC[0] : cx, y1         = prevC ? 2 * cy - prevC[1] : cy;
        const s          = { c: 'C', x1, y1, x2: args[0] + ox, y2: args[1] + oy, x: args[2] + ox, y: args[3] + oy };
        out.push(s); nextC = [s.x2, s.y2]; cx = s.x; cy = s.y; break;
      }
      case 'Q': {
        const s          = { c: 'Q', x1: args[0] + ox, y1: args[1] + oy, x: args[2] + ox, y: args[3] + oy };
        out.push(s); nextQ = [s.x1, s.y1]; cx = s.x; cy = s.y; break;
      }
      case 'T': {
        const x1         = prevQ ? 2 * cx - prevQ[0] : cx, y1         = prevQ ? 2 * cy - prevQ[1] : cy;
        const s          = { c: 'Q', x1, y1, x: args[0] + ox, y: args[1] + oy };
        out.push(s); nextQ = [x1, y1]; cx = s.x; cy = s.y; break;
      }
      case 'A': {
        const [rx, ry, rot, la, sw] = args;
        if (rx < 0 || ry < 0) throw new PathError('arc radii must be non-negative');
        if ((la !== 0 && la !== 1) || (sw !== 0 && sw !== 1)) throw new PathError('arc flags must be 0 or 1, written as separate numbers');
        cx = args[5] + ox; cy = args[6] + oy;
        out.push({ c: 'A', rx, ry, rot, large: la         , sweep: sw         , x: cx, y: cy });
        break;
      }
      default:
        throw new PathError(`unsupported command ${cmd}`);
    }
    prevC = nextC; prevQ = nextQ;
    if (out.length > PATH_LIMITS.maxSegments) throw new PathError(`more than ${PATH_LIMITS.maxSegments} segments`);
  }
  if (open) out.push({ c: 'Z' });
  if (subpaths > PATH_LIMITS.maxSubpaths) throw new PathError(`more than ${PATH_LIMITS.maxSubpaths} subpaths`);
  for (const s of bounded ? out : []) {
    for (const [k, v] of Object.entries(s)) {
      if (k === 'c' || typeof v !== 'number') continue;
      if (k === 'rot' || k === 'large' || k === 'sweep') continue;
      if (v < PATH_LIMITS.coordMin || v > PATH_LIMITS.coordMax) throw new PathError(`coordinate ${v} far outside the 0..100 viewBox`);
    }
  }
  return out;
}

function fmt(n        )         {
  const r = Math.round(n * 100) / 100;
  return (Object.is(r, -0) ? 0 : r).toString();
}

/** Compact absolute serialization built only from parsed numbers. */
function serializePath(segs           )         {
  const parts           = [];
  for (const s of segs) {
    switch (s.c) {
      case 'M': parts.push(`M${fmt(s.x)} ${fmt(s.y)}`); break;
      case 'L': parts.push(`L${fmt(s.x)} ${fmt(s.y)}`); break;
      case 'C': parts.push(`C${fmt(s.x1)} ${fmt(s.y1)} ${fmt(s.x2)} ${fmt(s.y2)} ${fmt(s.x)} ${fmt(s.y)}`); break;
      case 'Q': parts.push(`Q${fmt(s.x1)} ${fmt(s.y1)} ${fmt(s.x)} ${fmt(s.y)}`); break;
      case 'A': parts.push(`A${fmt(s.rx)} ${fmt(s.ry)} ${fmt(s.rot)} ${s.large} ${s.sweep} ${fmt(s.x)} ${fmt(s.y)}`); break;
      case 'Z': parts.push('Z'); break;
    }
  }
  return parts.join('');
}

/** Endpoint arc → sampled points (SVG implementation notes, F.6.5). */
function sampleArc(x0        , y0        , s                              , out         )       {
  let { rx, ry } = s;
  const { x, y } = s;
  if (rx === 0 || ry === 0 || (x0 === x && y0 === y)) { out.push([x, y]); return; }
  const phi = (s.rot * Math.PI) / 180;
  const cos = Math.cos(phi), sin = Math.sin(phi);
  const dx = (x0 - x) / 2, dy = (y0 - y) / 2;
  const x1p = cos * dx + sin * dy, y1p = -sin * dx + cos * dy;
  rx = Math.abs(rx); ry = Math.abs(ry);
  const lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry);
  if (lambda > 1) { const k = Math.sqrt(lambda); rx *= k; ry *= k; }
  const num = rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p;
  const den = rx * rx * y1p * y1p + ry * ry * x1p * x1p;
  let coef = Math.sqrt(Math.max(0, num / den));
  if (s.large === s.sweep) coef = -coef;
  const cxp = (coef * rx * y1p) / ry, cyp = (-coef * ry * x1p) / rx;
  const cx = cos * cxp - sin * cyp + (x0 + x) / 2;
  const cy = sin * cxp + cos * cyp + (y0 + y) / 2;
  const ang = (ux        , uy        , vx        , vy        ) => Math.atan2(ux * vy - uy * vx, ux * vx + uy * vy);
  const t1 = ang(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry);
  let dt = ang((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry);
  if (!s.sweep && dt > 0) dt -= 2 * Math.PI;
  if (s.sweep && dt < 0) dt += 2 * Math.PI;
  // Chords within FLATNESS of the arc: a chord over angle θ sags r(1 - cos(θ/2)).
  const step = 2 * Math.acos(Math.max(-1, 1 - FLATNESS / Math.max(rx, ry)));
  const steps = Math.min(256, Math.max(4, Math.ceil(Math.abs(dt) / step)));
  for (let k = 1; k <= steps; k++) {
    const t = t1 + (dt * k) / steps;
    const ex = rx * Math.cos(t), ey = ry * Math.sin(t);
    out.push([cos * ex - sin * ey + cx, sin * ex + cos * ey + cy]);
  }
}

/**
 * Largest gap, viewBox units, between a curve and the polygon that stands for it. Volume slices
 * follow that polygon while the flat core draws the real curve, so coarser chords show as facets
 * and teeth along the rim of large avatars.
 */
const FLATNESS = 0.02;

/** Flatten into closed polygons, one per subpath. */
function flattenPath(segs           )            {
  const polys            = [];
  let cur          = [];
  let px = 0, py = 0;
  for (const s of segs) {
    switch (s.c) {
      case 'M':
        if (cur.length) polys.push(cur);
        cur = [[s.x, s.y]]; px = s.x; py = s.y; break;
      case 'L': cur.push([s.x, s.y]); px = s.x; py = s.y; break;
      case 'C': {
        // Wang's bound: this many chords keep within FLATNESS of the curve.
        const m = Math.max(Math.hypot(px - 2 * s.x1 + s.x2, py - 2 * s.y1 + s.y2), Math.hypot(s.x1 - 2 * s.x2 + s.x, s.y1 - 2 * s.y2 + s.y));
        const n = Math.min(128, Math.max(2, Math.ceil(Math.sqrt((0.75 * m) / FLATNESS))));
        for (let k = 1; k <= n; k++) {
          const t = k / n, u = 1 - t;
          cur.push([
            u * u * u * px + 3 * u * u * t * s.x1 + 3 * u * t * t * s.x2 + t * t * t * s.x,
            u * u * u * py + 3 * u * u * t * s.y1 + 3 * u * t * t * s.y2 + t * t * t * s.y,
          ]);
        }
        px = s.x; py = s.y; break;
      }
      case 'Q': {
        const n = Math.min(128, Math.max(2, Math.ceil(Math.sqrt((0.25 * Math.hypot(px - 2 * s.x1 + s.x, py - 2 * s.y1 + s.y)) / FLATNESS))));
        for (let k = 1; k <= n; k++) {
          const t = k / n, u = 1 - t;
          cur.push([u * u * px + 2 * u * t * s.x1 + t * t * s.x, u * u * py + 2 * u * t * s.y1 + t * t * s.y]);
        }
        px = s.x; py = s.y; break;
      }
      case 'A': sampleArc(px, py, s, cur); px = s.x; py = s.y; break;
      case 'Z':
        if (cur.length) { polys.push(cur); px = cur[0][0]; py = cur[0][1]; }
        cur = []; break;
    }
  }
  if (cur.length) polys.push(cur);
  return polys.filter((p) => p.length >= 3);
}

/** Nonzero winding number of a point against all subpaths (SVG default fill rule). */
function winding(polys           , x        , y        )         {
  let w = 0;
  for (const poly of polys) {
    for (let i = 0, j = poly.length - 1; i < poly.length; j = i++) {
      const [xi, yi] = poly[i];
      const [xj, yj] = poly[j];
      if (yj <= y) {
        if (yi > y && (xi - xj) * (y - yj) - (x - xj) * (yi - yj) > 0) w++;
      } else if (yi <= y && (xi - xj) * (y - yj) - (x - xj) * (yi - yj) < 0) w--;
    }
  }
  return w;
}

function isInside(polys           , x        , y        )          {
  return winding(polys, x, y) !== 0;
}

/**
 * Nonzero inside flags for many points on one row (xs ascending), from a
 * single pass over the edges instead of one winding test per point.
 */
function insideRow(polys           , y        , xs          , out            )       {
  const hits                     = [];
  for (const poly of polys) {
    for (let i = 0, j = poly.length - 1; i < poly.length; j = i++) {
      const [xj, yj] = poly[j], [xi, yi] = poly[i];
      if (yj <= y && yi > y) hits.push([xj + ((y - yj) * (xi - xj)) / (yi - yj), 1]);
      else if (yi <= y && yj > y) hits.push([xj + ((y - yj) * (xi - xj)) / (yi - yj), -1]);
    }
  }
  hits.sort((a, b) => a[0] - b[0]);
  let w = 0, h = 0;
  for (let k = 0; k < xs.length; k++) {
    while (h < hits.length && hits[h][0] < xs[k]) w += hits[h++][1];
    out[k] = w !== 0 ? 1 : 0;
  }
}

/**
 * The edges of a set of polygons, listed by the horizontal bands they cross, for many point and
 * row tests against one outline. A query runs the arithmetic of `winding` or `insideRow` on the
 * edges of its band only. An edge outside the band cannot straddle the query's y, so it adds
 * nothing in the full pass either: the answers are the same, bit for bit.
 */
class EdgeBands {
  /** xj, yj, xi, yi per edge, in the order `winding` visits them. */
                   e              ;
                   start            ;
                   items            ;
                   y0        ;
                   inv        ;
                   n        ;
          hitX = new Float64Array(16);
          hitDir = new Int8Array(16);

  constructor(polys           ) {
    let count = 0;
    for (const poly of polys) count += poly.length;
    const e = this.e = new Float64Array(4 * count);
    let k = 0, lo = Infinity, hi = -Infinity, climb = 0;
    for (const poly of polys) {
      for (let i = 0, j = poly.length - 1; i < poly.length; j = i++) {
        const yj = poly[j][1], yi = poly[i][1];
        e[k] = poly[j][0]; e[k + 1] = yj; e[k + 2] = poly[i][0]; e[k + 3] = yi;
        k += 4;
        if (yj < lo) lo = yj;
        if (yj > hi) hi = yj;
        climb += Math.abs(yi - yj);
      }
    }
    // About four edges to a band, but fewer bands where the edges are tall: an edge is listed in
    // every band it crosses, and the lists should not outgrow the outline (a few entries an edge).
    const tall = climb > 0 ? Math.floor((3 * count * (hi - lo)) / climb) : Infinity;
    const n = this.n = Math.max(1, Math.min(512, Math.ceil(count / 4), tall));
    this.y0 = count ? lo : 0;
    this.inv = hi > lo ? n / (hi - lo) : 0;
    // Counting sort of the edges into every band their y range touches.
    const start = this.start = new Int32Array(n + 1);
    for (k = 0; k < e.length; k += 4) {
      const a = this.band(Math.min(e[k + 1], e[k + 3])), b = this.band(Math.max(e[k + 1], e[k + 3]));
      for (let q = a; q <= b; q++) start[q + 1]++;
    }
    for (let q = 0; q < n; q++) start[q + 1] += start[q];
    const items = this.items = new Int32Array(start[n]);
    const next = start.slice(0, n);
    for (k = 0; k < e.length; k += 4) {
      const a = this.band(Math.min(e[k + 1], e[k + 3])), b = this.band(Math.max(e[k + 1], e[k + 3]));
      for (let q = a; q <= b; q++) items[next[q]++] = k;
    }
  }

  /** Monotonic in y, so an edge is listed in the band of every y between its ends. */
          band(y        )         {
    const q = Math.floor((y - this.y0) * this.inv);
    return q >= this.n ? this.n - 1 : q > 0 ? q : 0;
  }

  /** Same as `winding(polys, x, y)`. */
  winding(x        , y        )         {
    const { e, items } = this;
    const b = this.band(y);
    let w = 0;
    for (let q = this.start[b], end = this.start[b + 1]; q < end; q++) {
      const k = items[q];
      const xj = e[k], yj = e[k + 1], xi = e[k + 2], yi = e[k + 3];
      if (yj <= y) {
        if (yi > y && (xi - xj) * (y - yj) - (x - xj) * (yi - yj) > 0) w++;
      } else if (yi <= y && (xi - xj) * (y - yj) - (x - xj) * (yi - yj) < 0) w--;
    }
    return w;
  }

  /** The row's crossings, sorted by x, left in hitX and hitDir. Returns how many. */
          crossings(y        )         {
    const { e, items } = this;
    const b = this.band(y);
    const end = this.start[b + 1];
    if (end - this.start[b] > this.hitX.length) {
      this.hitX = new Float64Array(2 * (end - this.start[b]));
      this.hitDir = new Int8Array(this.hitX.length);
    }
    const hx = this.hitX, hd = this.hitDir;
    let n = 0;
    for (let q = this.start[b]; q < end; q++) {
      const k = items[q];
      const xj = e[k], yj = e[k + 1], xi = e[k + 2], yi = e[k + 3];
      let dir = 0;
      if (yj <= y && yi > y) dir = 1;
      else if (yi <= y && yj > y) dir = -1;
      else continue;
      const x = xj + ((y - yj) * (xi - xj)) / (yi - yj);
      // Insertion sort: a row has a handful of crossings. Ties may land in any order, since
      // crossings at one x are always counted together.
      let m = n++;
      for (; m > 0 && hx[m - 1] > x; m--) { hx[m] = hx[m - 1]; hd[m] = hd[m - 1]; }
      hx[m] = x; hd[m] = dir;
    }
    return n;
  }

  /** Same as `insideRow(polys, y, xs, out)`. */
  insideRow(y        , xs                   , out            )       {
    const n = this.crossings(y);
    const hx = this.hitX, hd = this.hitDir;
    let w = 0, h = 0;
    for (let k = 0; k < xs.length; k++) {
      while (h < n && hx[h] < xs[k]) w += hd[h++];
      out[k] = w !== 0 ? 1 : 0;
    }
  }

  /** One flag of `insideRow`: what it reports for a row at `y` with `x` among its points. */
  insideRowAt(x        , y        )          {
    const n = this.crossings(y);
    let w = 0;
    for (let h = 0; h < n && this.hitX[h] < x; h++) w += this.hitDir[h];
    return w !== 0;
  }
}

const bands = new WeakMap                      ();

/** The band index of these polygons, built once per array. They must not change afterwards. */
function edgeBands(polys           )            {
  let index = bands.get(polys);
  if (!index) bands.set(polys, index = new EdgeBands(polys));
  return index;
}

function bounds(polys           )         {
  const b = { minX: Infinity, minY: Infinity, maxX: -Infinity, maxY: -Infinity };
  for (const p of polys) for (let k = 0; k < p.length; k++) {
    const x = p[k][0], y = p[k][1];
    if (x < b.minX) b.minX = x;
    if (y < b.minY) b.minY = y;
    if (x > b.maxX) b.maxX = x;
    if (y > b.maxY) b.maxY = y;
  }
  return b;
}

/** Filled area estimated on a 1-unit sample grid (nonzero rule). */
function filledArea(polys           , b         = bounds(polys))         {
  let n = 0;
  const xs           = [];
  for (let x = Math.floor(b.minX) + 0.5; x < b.maxX; x += 1) xs.push(x);
  const row = new Uint8Array(xs.length);
  const index = edgeBands(polys);
  for (let y = Math.floor(b.minY) + 0.5; y < b.maxY; y += 1) {
    index.insideRow(y, xs, row);
    for (const v of row) n += v;
  }
  return n;
}

/** Split normalized segments into one segment list per subpath. */
function splitSubpaths(segs           )              {
  const out              = [];
  for (const s of segs) {
    if (s.c === 'M') out.push([]);
    out[out.length - 1]?.push(s);
  }
  return out;
}
/** Neutral eye size at scale 1, viewBox units. */
const EYE_W = 4;
const EYE_H = 11;
/** Hard limits; the contract's soft target for the body is 8..92. */
const BODY_MIN = 6;
const BODY_MAX = 94;
const EYE_MARGIN = 1.2;
/**
 * Max gaze travel of the eyes inside the face at scale 1. Deliberately small:
 * a subtle shift reads as looking around, and the enlarged eyes stay well
 * inside the face instead of sliding toward its edge.
 */
const GAZE_X = 1.5;
const GAZE_Y = 1.1;
/**
 * Happy-eye arc, as fractions of the drawn eye size (w = width, h = height):
 * a quadratic from (x ∓ halfWidth·w, y + base·h) through the control point
 * (x, y − peak·h), stroked `stroke`·w wide with round caps.
 */
const HAPPY_ARC = { halfWidth: 0.72, base: 0.1, peak: 0.42, stroke: 0.6 }         ;
/** Gap the renderer keeps between every drawn eye shape and the outline while the eyes look around. */
const EYE_CLEARANCE = 1.5;

const TOP_KEYS = ['version', 'id', 'name', 'body', 'eyes'];
const EYE_KEYS = ['x', 'y', 'spacing', 'scale'];

                                      

/** Holes up to this area count as small details (buttons, sockets). The renderer cuts every hole through. */
const RECESS_MAX_AREA = 110;

function isRecord(v         )                               {
  return typeof v === 'object' && v !== null && !Array.isArray(v);
}

function num(v         )              {
  return typeof v === 'number' && Number.isFinite(v);
}

/** Points on the outline of an eye pill expanded by `margin`. */
function eyeOutline(cx        , cy        , scale        , margin        )          {
  const hw = (EYE_W * scale) / 2 + margin;
  const hh = (EYE_H * scale) / 2 + margin;
  const pts          = [];
  const straight = hh - hw; // half-length of the straight flank
  for (let k = 0; k < 16; k++) {
    const a = (k / 16) * Math.PI * 2;
    const x = Math.cos(a) * hw;
    const y = Math.sin(a) * hw + Math.sign(Math.sin(a)) * Math.max(0, straight);
    pts.push([cx + x, cy + y]);
  }
  for (const f of [-0.5, 0, 0.5]) {
    pts.push([cx - hw, cy + f * straight], [cx + hw, cy + f * straight]);
  }
  pts.push([cx, cy]);
  return pts;
}

/** Outline points of every shape the renderer may draw for one eye (pill and happy arc), expanded by `margin`. */
function drawnEyeOutline(cx        , cy        , scale        , margin        )          {
  const pts = eyeOutline(cx, cy, scale, margin);
  const w = EYE_W * scale, h = EYE_H * scale;
  const x0 = cx - HAPPY_ARC.halfWidth * w, x1 = cx + HAPPY_ARC.halfWidth * w;
  const yb = cy + HAPPY_ARC.base * h, yc = cy - HAPPY_ARC.peak * h;
  const r = (HAPPY_ARC.stroke * w) / 2 + margin;
  for (let i = 0; i <= 8; i++) {
    const t = i / 8, m = 1 - t;
    const x = m * m * x0 + 2 * m * t * cx + t * t * x1;
    const y = (m * m + t * t) * yb + 2 * m * t * yc;
    for (let k = 0; k < 8; k++) {
      const a = (k / 8) * Math.PI * 2;
      pts.push([x + Math.cos(a) * r, y + Math.sin(a) * r]);
    }
  }
  return pts;
}

function eyeCenters(eyes            )                 {
  return [[eyes.x - eyes.spacing / 2, eyes.y], [eyes.x + eyes.spacing / 2, eyes.y]];
}

function eyesFit(polys           , eyes            , dx        , dy        , margin        )               {
  const index = edgeBands(polys);
  for (const [cx, cy] of eyeCenters(eyes)) {
    for (const [x, y] of eyeOutline(cx + dx, cy + dy, eyes.scale, margin)) {
      if (index.winding(x, y) === 0) return [x, y];
    }
  }
  return null;
}

/** Like eyesFit, but for everything the renderer draws: the pill and the wider happy arc. */
function drawnEyesFit(polys           , eyes            , dx        , dy        , margin        )               {
  const index = edgeBands(polys);
  for (const [cx, cy] of eyeCenters(eyes)) {
    for (const [x, y] of drawnEyeOutline(cx + dx, cy + dy, eyes.scale, margin)) {
      if (index.winding(x, y) === 0) return [x, y];
    }
  }
  return null;
}

/** Largest gap (viewBox units, to 0.1) between the drawn eyes at rest and the outline; 0 when they touch it. */
function eyeClearance(polys           , eyes            )         {
  if (drawnEyesFit(polys, eyes, 0, 0, 0)) return 0;
  let lo = 0, hi = 20;
  while (hi - lo > 0.05) {
    const mid = (lo + hi) / 2;
    if (drawnEyesFit(polys, eyes, 0, 0, mid)) hi = mid;
    else lo = mid;
  }
  return Math.floor(lo * 10) / 10;
}

/**
 * How far (0..1 of GAZE_X/GAZE_Y) the drawn eyes can travel each way and keep
 * EYE_CLEARANCE from the outline.
 */
function gazeRange(polys           , eyes            )            {
  const reach = (ux        , uy        ) => {
    for (const k of [1, 0.8, 0.6, 0.4, 0.2]) {
      if (!drawnEyesFit(polys, eyes, ux * k * GAZE_X * eyes.scale, uy * k * GAZE_Y * eyes.scale, EYE_CLEARANCE)) return k;
    }
    return 0;
  };
  return { left: reach(-1, 0), right: reach(1, 0), up: reach(0, -1), down: reach(0, 1) };
}

function analyzeBody(path        , bounded = true)               {
  const segs = parsePath(path, bounded);
  const polys = flattenPath(segs);
  const b = bounds(polys);
  const whole = edgeBands(polys);
  const holes             = [];
  const subpaths                = [];
  for (const sub of splitSubpaths(segs)) {
    const own = flattenPath(sub);
    if (!own.length) continue;
    const ob = bounds(own);
    let inside = 0, cut = 0;
    let probe               = null, cutProbe               = null;
    // Small subpaths (buttons, sockets) need a fine grid; big ones classify fine on a coarser one.
    const step = (ob.maxX - ob.minX) * (ob.maxY - ob.minY) < 900 ? 0.5 : 1;
    const alone = own.length === polys.length;
    const xs           = [];
    for (let x = Math.floor(ob.minX) + step / 2; x < ob.maxX; x += step) xs.push(x);
    const mine = new Uint8Array(xs.length), all = new Uint8Array(xs.length);
    const self = edgeBands(own);
    for (let y = Math.floor(ob.minY) + step / 2; y < ob.maxY; y += step) {
      self.insideRow(y, xs, mine);
      if (!alone) whole.insideRow(y, xs, all);
      for (let k = 0; k < xs.length; k++) {
        if (!mine[k]) continue;
        inside++;
        probe ??= [xs[k], y];
        if (!alone && !all[k]) { cut++; cutProbe ??= [xs[k], y]; }
      }
    }
    cut *= step * step * 4;
    inside *= step * step * 4;
    const d = serializePath(sub);
    // A subpath that is mostly empty under the full fill rule is a cut-out.
    const hole = inside > 0 && cut / inside > 0.6;
    if (hole) holes.push({ d, area: Math.round(cut / 4) });
    subpaths.push({ d, polys: own, hole, probe: hole ? cutProbe : probe });
  }
  return { polys, bounds: b, area: filledArea(polys, b), holes, subpaths };
}

const r1 = (n        ) => Math.round(n * 10) / 10;

function validateAvatar(input         )                   {
  const errors           = [];
  if (!isRecord(input)) return { ok: false, errors: ['definition must be a JSON object'] };

  for (const k of Object.keys(input)) if (!TOP_KEYS.includes(k)) errors.push(`unknown field "${k}" (allowed: ${TOP_KEYS.join(', ')})`);
  if (input.version !== 1) errors.push('version must be 1');

  const id = input.id;
  if (typeof id !== 'string' || !/^[a-z0-9](?:[a-z0-9-]{0,38}[a-z0-9])?$/.test(id)) {
    errors.push('id must be a lowercase slug of 1-40 chars [a-z0-9-]');
  }
  const name = typeof input.name === 'string' ? input.name.trim() : '';
  if (!name || name.length > 40 || /[\u0000-\u001f<>]/.test(name)) {
    errors.push('name must be 1-40 printable characters without < or >');
  }

  let path                = null;
  if (!isRecord(input.body)) errors.push('body must be an object { "path": "..." }');
  else {
    for (const k of Object.keys(input.body)) if (k !== 'path') errors.push(`unknown field "body.${k}" (only "path" is allowed)`);
    if (typeof input.body.path !== 'string') errors.push('body.path must be a string');
    else path = input.body.path;
  }

  let eyes                    = null;
  if (!isRecord(input.eyes)) errors.push('eyes must be an object { x, y, spacing, scale }');
  else {
    const e = input.eyes;
    for (const k of Object.keys(e)) if (!EYE_KEYS.includes(k)) errors.push(`unknown field "eyes.${k}" (allowed: ${EYE_KEYS.join(', ')})`);
    const bad = EYE_KEYS.filter((k) => !num(e[k]));
    if (bad.length) errors.push(`eyes.${bad.join(', eyes.')} must be finite numbers`);
    else {
      eyes = { x: e.x          , y: e.y          , spacing: e.spacing          , scale: e.scale           };
      if (eyes.scale < 0.6 || eyes.scale > 1.8) errors.push(`eyes.scale ${eyes.scale} out of range 0.6..1.8`);
      const minSpacing = EYE_W * eyes.scale * 1.75;
      if (eyes.spacing < minSpacing || eyes.spacing > 40) {
        errors.push(`eyes.spacing ${eyes.spacing} out of range ${r1(minSpacing)}..40 for scale ${eyes.scale}`);
      }
    }
  }

  let normalized = '';
  let body                      = null;
  if (path !== null) {
    try {
      const segs = parsePath(path);
      normalized = serializePath(segs);
      body = analyzeBody(normalized);
    } catch (err) {
      if (err instanceof PathError) errors.push(`body.path: ${err.message}`);
      else throw err;
    }
  }

  if (body) {
    const b = body.bounds;
    const out           = [];
    if (b.minX < BODY_MIN) out.push(`left edge x=${r1(b.minX)}`);
    if (b.minY < BODY_MIN) out.push(`top edge y=${r1(b.minY)}`);
    if (b.maxX > BODY_MAX) out.push(`right edge x=${r1(b.maxX)}`);
    if (b.maxY > BODY_MAX) out.push(`bottom edge y=${r1(b.maxY)}`);
    if (out.length) errors.push(`body.path leaves the safe area (${out.join(', ')}); keep geometry within 8..92`);
    const w = b.maxX - b.minX, h = b.maxY - b.minY;
    if (Math.max(w, h) < 40 || Math.min(w, h) < 14) {
      errors.push(`body is too small (${r1(w)}x${r1(h)}); use at least 40 units on the long side and 14 on the short side`);
    }
    if (body.area < 600) errors.push(`body fill area ${body.area} is too thin to carry eyes; must be at least 600 units²`);

    if (eyes) {
      const miss = eyesFit(body.polys, eyes, 0, 0, EYE_MARGIN);
      if (miss) {
        errors.push(
          `eyes must sit inside the body with ${EYE_MARGIN} units margin; point (${r1(miss[0])}, ${r1(miss[1])}) is outside or in a hole. ` +
          'Move eyes.x/y toward the widest solid area, reduce spacing or scale.',
        );
      }
    }
  }

  if (errors.length || !eyes) return { ok: false, errors };
  return {
    ok: true,
    value: { version: 1, id: id          , name, body: { path: normalized }, eyes: { ...eyes } },
  };
}
function avatarGeometry(json) {
    const result = validateAvatar(JSON.parse(json));
    if (!result.ok) return null;
    const {body, eyes} = result.value;
    const polygons = flattenPath(parsePath(body.path));
    return JSON.stringify({polygons, eyes, range: gazeRange(polygons, eyes)});
}
