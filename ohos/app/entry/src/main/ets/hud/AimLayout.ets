// Where the confirm / cancel row goes while a building or a superweapon is
// aimed: a port of android/vera-activity/.../AimLayout.kt.

/** Where the aimed building or superweapon icon is, as window fractions. */
export class AimAnchor {
  x: number;
  y: number;
  w: number;
  h: number;

  constructor(x: number, y: number, w: number, h: number) {
    this.x = x;
    this.y = y;
    this.w = w;
    this.h = h;
  }
}

export class AimRect {
  left: number;
  top: number;
  width: number;
  height: number;

  constructor(left: number, top: number, width: number, height: number) {
    this.left = left;
    this.top = top;
    this.width = width;
    this.height = height;
  }
}

function clamp(value: number, low: number, high: number): number {
  return Math.min(Math.max(value, low), Math.max(low, high));
}

function overlapArea(a: AimRect, b: AimRect): number {
  const width = Math.max(0, Math.min(a.left + a.width, b.left + b.width) - Math.max(a.left, b.left));
  const height = Math.max(0, Math.min(a.top + a.height, b.top + b.height) - Math.max(a.top, b.top));
  return width * height;
}

/** The aimed target's SHP rectangle in window units. */
export function aimTargetRect(anchor: AimAnchor, screenW: number, screenH: number): AimRect {
  return new AimRect(
    Math.round(anchor.x * screenW),
    Math.round(anchor.y * screenH),
    Math.round(anchor.w * screenW),
    Math.round(anchor.h * screenH),
  );
}

/**
 * The confirm row's rectangle above the aimed target, kept in the safe area
 * and moved aside from the corner controls, the minimap and the target
 * itself where possible.
 */
export function aimRect(
  anchor: AimAnchor,
  screenW: number,
  screenH: number,
  rowW: number,
  rowH: number,
  insetLeft: number,
  insetRight: number,
  insetTop: number,
  margin: number,
  obstacles: AimRect[],
): AimRect {
  const target = aimTargetRect(anchor, screenW, screenH);
  const safeLeft = insetLeft + margin;
  const maxLeft = Math.max(safeLeft, screenW - insetRight - margin - rowW);
  const minTop = insetTop + margin;
  const centerX = Math.round(target.left + target.width / 2 - rowW / 2);
  const aboveTop = Math.max(minTop, target.top - rowH - margin);
  const xs: number[] = [centerX, safeLeft, maxLeft];
  for (const obstacle of obstacles) {
    xs.push(obstacle.left - rowW - margin);
    xs.push(obstacle.left + obstacle.width + margin);
  }
  xs.push(target.left - rowW - margin);
  xs.push(target.left + target.width + margin);
  const ys: number[] = [aboveTop, minTop];
  let best = new AimRect(clamp(centerX, safeLeft, maxLeft), aboveTop, rowW, rowH);
  let bestScore = Number.MAX_VALUE;
  for (const x of xs) {
    for (const y of ys) {
      const candidate = new AimRect(clamp(x, safeLeft, maxLeft), Math.max(minTop, y), rowW, rowH);
      let score = Math.abs(candidate.left - centerX) * 0.01;
      for (const obstacle of obstacles) {
        score += overlapArea(candidate, obstacle);
      }
      // Covering the target is worse than covering a control.
      score += overlapArea(candidate, target) * 4;
      if (score < bestScore) {
        bestScore = score;
        best = candidate;
      }
    }
  }
  return best;
}

/** The camera stick's pan direction for a finger at (x, y) from its centre. */
export function stickDirection(x: number, y: number, radius: number): number[] {
  const distance = Math.hypot(x, y);
  if (radius <= 0 || distance <= radius * 0.12) {
    return [0, 0];
  }
  const amount = Math.min(1, (distance / radius - 0.12) / 0.88);
  return [(x / distance) * amount, (y / distance) * amount];
}
