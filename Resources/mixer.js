// Paint mixing for LAVA Studio. Adapted from NotanStudio oil-mixing.js and oil-target.js.
// Uses spectral.js (Kubelka-Munk approximation). Expects globalThis.PAINTS = [{name, brand, hex}, ...].
(function () {
  const S = globalThis.spectral;
  const colors = globalThis.PAINTS.map(p => new S.Color(p.hex));
  const toRgb = hex => [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16));
  function oilMixture(a, b, bPercent, whitePercent, whitePaint) {
    const t = Math.max(0, Math.min(100, bPercent)) / 100, w = Math.max(0, Math.min(100, whitePercent)) / 100;
    const weights = [(1 - t) * (1 - w), t * (1 - w), w], indices = [a, b, whitePaint];
    const active = indices.map((index, i) => [colors[index], weights[i]]).filter(([, weight]) => weight > 0);
    const hex = (active.length === 1 ? active[0][0] : S.mix(...active)).toString();
    return { hex, rgb: toRgb(hex) };
  }
  const mul = (m, v) => m.map(row => row.reduce((s, x, i) => s + x * v[i], 0));
  const d65 = [0.95047, 1, 1.08883];
  function rgbLab(rgb) {
    const v = rgb.map(x => { x /= 255; return x <= 0.04045 ? x / 12.92 : ((x + 0.055) / 1.055) ** 2.4; });
    const xyz = mul([[0.4124564, 0.3575761, 0.1804375], [0.2126729, 0.7151522, 0.072175], [0.0193339, 0.119192, 0.9503041]], v);
    const f = xyz.map((q, i) => { const t = q / d65[i]; return t > (6 / 29) ** 3 ? Math.cbrt(t) : t / (3 * (6 / 29) ** 2) + 4 / 29; });
    return [116 * f[1] - 16, 500 * (f[0] - f[1]), 200 * (f[1] - f[2])];
  }
  // target: [r,g,b]; indices: owned paint indices; whitePaint: index or -1
  globalThis.closestOwnedRecipe = function (target, indices, whitePaint) {
    const paints = [...new Set(indices)];
    if (!paints.length) return null;
    const lab = rgbLab(target), hasWhite = whitePaint >= 0 && paints.includes(whitePaint);
    let best = null;
    const check = (paint, second, ratio, white) => {
      const mix = oilMixture(paint, second, ratio, white, hasWhite ? whitePaint : paint);
      const deltaE = Math.hypot(...rgbLab(mix.rgb).map((x, i) => x - lab[i]));
      if (!best || deltaE < best.deltaE) best = { hex: mix.hex, paint, second, ratio, white, deltaE };
    };
    const colorPaints = paints.filter(p => p !== whitePaint);
    const pool = colorPaints.length ? colorPaints : paints;
    for (let a = 0; a < pool.length; a++) for (let b = a; b < pool.length; b++)
      for (const ratio of (a === b ? [0] : [0, 20, 40, 60, 80, 100]))
        for (const white of (hasWhite ? [0, 20, 40, 60, 80, 95] : [0])) check(pool[a], pool[b], ratio, white);
    for (const step of [5, 1]) for (let it = 0; it < 20; it++) {
      const c = best;
      for (const dr of [-step, 0, step]) for (const dw of (hasWhite ? [-step, 0, step] : [0]))
        check(c.paint, c.second, Math.max(0, Math.min(100, c.ratio + dr)), Math.max(0, Math.min(100, c.white + dw)));
      if (best === c) break;
    }
    return JSON.stringify(best);
  };
})();
