'use strict';

(function (root) {
  var D65_XN = 95.047;
  var D65_YN = 100.0;
  var D65_ZN = 108.883;

  function clampByte(v) {
    return Math.max(0, Math.min(255, Math.round(v)));
  }

  function hexToRgb(hex) {
    if (typeof hex !== 'string' || !/^#[0-9a-f]{6}$/i.test(hex.trim())) return null;
    var clean = hex.trim().slice(1);
    return {
      r: parseInt(clean.slice(0, 2), 16),
      g: parseInt(clean.slice(2, 4), 16),
      b: parseInt(clean.slice(4, 6), 16)
    };
  }

  function rgbToHex(r, g, b) {
    return (
      '#' +
      [clampByte(r), clampByte(g), clampByte(b)]
        .map(function (v) {
          return v.toString(16).padStart(2, '0');
        })
        .join('')
        .toUpperCase()
    );
  }

  function toLinear(channel) {
    var v = channel / 255;
    return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
  }

  function fXyz(t) {
    var delta = 6 / 29;
    return t > Math.pow(delta, 3) ? Math.cbrt(t) : t / (3 * Math.pow(delta, 2)) + 4 / 29;
  }

  function rgbToLab(r, g, b) {
    var lr = toLinear(r);
    var lg = toLinear(g);
    var lb = toLinear(b);

    var x = (lr * 0.4124564 + lg * 0.3575761 + lb * 0.1804375) * 100;
    var y = (lr * 0.2126729 + lg * 0.7151522 + lb * 0.072175) * 100;
    var z = (lr * 0.0193339 + lg * 0.119192 + lb * 0.9503041) * 100;

    var fx = fXyz(x / D65_XN);
    var fy = fXyz(y / D65_YN);
    var fz = fXyz(z / D65_ZN);

    return {
      l: Math.max(0, 116 * fy - 16),
      a: 500 * (fx - fy),
      b: 200 * (fy - fz)
    };
  }

  function deg2rad(deg) {
    return (deg * Math.PI) / 180;
  }

  function rad2deg(rad) {
    return (rad * 180) / Math.PI;
  }

  function deltaE00(lab1, lab2) {
    var l1 = lab1.l;
    var a1 = lab1.a;
    var b1 = lab1.b;
    var l2 = lab2.l;
    var a2 = lab2.a;
    var b2 = lab2.b;

    var c1 = Math.sqrt(a1 * a1 + b1 * b1);
    var c2 = Math.sqrt(a2 * a2 + b2 * b2);
    var cBar = (c1 + c2) / 2;

    var cBar7 = Math.pow(cBar, 7);
    var g = 0.5 * (1 - Math.sqrt(cBar7 / (cBar7 + Math.pow(25, 7))));

    var a1Prime = (1 + g) * a1;
    var a2Prime = (1 + g) * a2;

    var c1Prime = Math.sqrt(a1Prime * a1Prime + b1 * b1);
    var c2Prime = Math.sqrt(a2Prime * a2Prime + b2 * b2);

    var h1Prime = rad2deg(Math.atan2(b1, a1Prime));
    if (h1Prime < 0) h1Prime += 360;

    var h2Prime = rad2deg(Math.atan2(b2, a2Prime));
    if (h2Prime < 0) h2Prime += 360;

    var deltaLPrime = l2 - l1;
    var deltaCPrime = c2Prime - c1Prime;

    var deltaHPrimeDegrees = 0;
    if (c1Prime * c2Prime !== 0) {
      var diff = h2Prime - h1Prime;
      if (Math.abs(diff) <= 180) {
        deltaHPrimeDegrees = diff;
      } else if (diff > 180) {
        deltaHPrimeDegrees = diff - 360;
      } else {
        deltaHPrimeDegrees = diff + 360;
      }
    }
    var deltaHPrime = 2 * Math.sqrt(c1Prime * c2Prime) * Math.sin(deg2rad(deltaHPrimeDegrees / 2));

    var lBarPrime = (l1 + l2) / 2;
    var cBarPrime = (c1Prime + c2Prime) / 2;

    var hBarPrime = 0;
    if (c1Prime * c2Prime === 0) {
      hBarPrime = h1Prime + h2Prime;
    } else {
      var hDiff = Math.abs(h1Prime - h2Prime);
      var hSum = h1Prime + h2Prime;
      if (hDiff <= 180) {
        hBarPrime = hSum / 2;
      } else if (hSum < 360) {
        hBarPrime = (hSum + 360) / 2;
      } else {
        hBarPrime = (hSum - 360) / 2;
      }
    }

    var t =
      1 -
      0.17 * Math.cos(deg2rad(hBarPrime - 30)) +
      0.24 * Math.cos(deg2rad(2 * hBarPrime)) +
      0.32 * Math.cos(deg2rad(3 * hBarPrime + 6)) -
      0.2 * Math.cos(deg2rad(4 * hBarPrime - 63));

    var deltaTheta = 30 * Math.exp(-Math.pow((hBarPrime - 275) / 25, 2));
    var cBarPrime7 = Math.pow(cBarPrime, 7);
    var rc = 2 * Math.sqrt(cBarPrime7 / (cBarPrime7 + Math.pow(25, 7)));

    var lBarMinus50Sq = Math.pow(lBarPrime - 50, 2);
    var sL = 1 + (0.015 * lBarMinus50Sq) / Math.sqrt(20 + lBarMinus50Sq);
    var sC = 1 + 0.045 * cBarPrime;
    var sH = 1 + 0.015 * cBarPrime * t;
    var rT = -Math.sin(deg2rad(2 * deltaTheta)) * rc;

    var lTerm = deltaLPrime / sL;
    var cTerm = deltaCPrime / sC;
    var hTerm = deltaHPrime / sH;

    var deltaE00Sq = lTerm * lTerm + cTerm * cTerm + hTerm * hTerm + rT * cTerm * hTerm;
    return Math.sqrt(Math.max(0, deltaE00Sq));
  }

  function collectBuckets(data, ignorePale) {
    var buckets = new Map();
    for (var i = 0; i < data.length; i += 4) {
      if (data[i + 3] < 128) continue;
      var r = data[i];
      var g = data[i + 1];
      var b = data[i + 2];

      if (ignorePale) {
        if (r > 246 && g > 246 && b > 246) continue;
        var lab = rgbToLab(r, g, b);
        var chroma = Math.hypot(lab.a, lab.b);
        if (lab.l > 92 && chroma < 14) continue;
        if (lab.l < 8 && chroma < 8) continue;
      }

      var qr = Math.min(255, Math.round(r / 16) * 16);
      var qg = Math.min(255, Math.round(g / 16) * 16);
      var qb = Math.min(255, Math.round(b / 16) * 16);
      var key = qr + ',' + qg + ',' + qb;
      var entry = buckets.get(key);
      if (!entry) {
        entry = { count: 0, r: 0, g: 0, b: 0 };
        buckets.set(key, entry);
      }
      entry.count += 1;
      entry.r += r;
      entry.g += g;
      entry.b += b;
    }
    return buckets;
  }

  function extractMoodboardPalette(imageData, options) {
    var opts = options || {};
    var ignorePale = opts.ignorePale !== false;
    var mode = opts.mode === 'dominant' ? 'dominant' : 'vibrant';
    var maxCandidates = opts.maxCandidates || 8;
    var data = imageData && imageData.data ? imageData.data : imageData;
    if (!data || data.length < 4) return { candidates: [], top4: [] };

    var buckets = collectBuckets(data, ignorePale);
    var survivingPixels = 0;
    buckets.forEach(function (entry) {
      survivingPixels += entry.count;
    });
    if (ignorePale && survivingPixels < 16) {
      buckets = collectBuckets(data, false);
    }
    if (buckets.size === 0) return { candidates: [], top4: [] };

    var scored = [];
    buckets.forEach(function (entry) {
      var r = clampByte(entry.r / entry.count);
      var g = clampByte(entry.g / entry.count);
      var b = clampByte(entry.b / entry.count);
      var lab = rgbToLab(r, g, b);
      var chroma = Math.hypot(lab.a, lab.b);
      var score =
        mode === 'vibrant'
          ? Math.sqrt(entry.count) * (1 + chroma / 28)
          : entry.count * (1 + chroma / 120);

      scored.push({
        hex: rgbToHex(r, g, b),
        rgb: { r: r, g: g, b: b },
        lab: lab,
        chroma: chroma,
        count: entry.count,
        score: score
      });
    });

    scored.sort(function (a, b) {
      return b.score - a.score;
    });

    var candidates = [];
    var thresholds = [14, 10, 6.5, 3.5, 1.5, 0];
    for (var ti = 0; ti < thresholds.length && candidates.length < maxCandidates; ti += 1) {
      var minDe = thresholds[ti];
      for (var si = 0; si < scored.length && candidates.length < maxCandidates; si += 1) {
        var item = scored[si];
        var alreadyPicked = candidates.some(function (picked) {
          return picked.hex === item.hex;
        });
        if (alreadyPicked) continue;

        var farEnough = candidates.every(function (picked) {
          return deltaE00(picked.lab, item.lab) >= minDe;
        });
        if (farEnough) candidates.push(item);
      }
    }

    var topItems = [];
    var topThresholds = [12, 8, 5, 2, 0];
    for (var tti = 0; tti < topThresholds.length && topItems.length < 4; tti += 1) {
      var tMinDe = topThresholds[tti];
      for (var ci = 0; ci < candidates.length && topItems.length < 4; ci += 1) {
        var cand = candidates[ci];
        if (topItems.indexOf(cand) !== -1) continue;
        var distinct = topItems.every(function (picked) {
          return deltaE00(picked.lab, cand.lab) >= tMinDe;
        });
        if (distinct) topItems.push(cand);
      }
    }
    while (topItems.length > 0 && topItems.length < 4) {
      topItems.push(topItems[topItems.length % candidates.length] || topItems[0]);
    }

    if (mode === 'vibrant') {
      topItems = topItems.slice().sort(function (a, b) {
        return a.lab.l - b.lab.l;
      });
    }

    return {
      candidates: candidates.map(function (item) {
        return {
          hex: item.hex,
          rgb: item.rgb,
          lab: item.lab,
          count: item.count,
          score: item.score
        };
      }),
      top4: topItems.map(function (item) {
        return item.hex;
      })
    };
  }

  function sampleCleanRoiColor(rgba, imgW, imgH, x0, y0, w, h) {
    if (!rgba || imgW <= 0 || imgH <= 0) return null;

    var sx;
    var sy;
    var ex;
    var ey;
    if ((w || 0) <= 1 && (h || 0) <= 1) {
      var cx = Math.max(0, Math.min(imgW - 1, Math.round(x0)));
      var cy = Math.max(0, Math.min(imgH - 1, Math.round(y0)));
      sx = Math.max(0, cx - 4);
      sy = Math.max(0, cy - 4);
      ex = Math.min(imgW - 1, cx + 4);
      ey = Math.min(imgH - 1, cy + 4);
    } else {
      sx = Math.max(0, Math.min(imgW - 1, Math.floor(x0)));
      sy = Math.max(0, Math.min(imgH - 1, Math.floor(y0)));
      ex = Math.max(sx, Math.min(imgW - 1, Math.ceil(x0 + w) - 1));
      ey = Math.max(sy, Math.min(imgH - 1, Math.ceil(y0 + h) - 1));
    }

    var opaqueSamples = [];
    var allSamples = [];
    for (var y = sy; y <= ey; y += 1) {
      for (var x = sx; x <= ex; x += 1) {
        var idx = (y * imgW + x) * 4;
        var r = rgba[idx];
        var g = rgba[idx + 1];
        var b = rgba[idx + 2];
        var a = rgba[idx + 3];
        var lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        var sample = { r: r, g: g, b: b, lum: lum };
        allSamples.push(sample);
        if (a >= 64) opaqueSamples.push(sample);
      }
    }

    var pool = opaqueSamples.length > 0 ? opaqueSamples : allSamples;
    if (pool.length === 0) return null;

    var chosen = pool;
    if (pool.length >= 12) {
      var sorted = pool.slice().sort(function (a, b) {
        return a.lum - b.lum;
      });
      var trim = Math.floor(sorted.length * 0.1);
      chosen = sorted.slice(trim, sorted.length - trim);
    }

    var sumR = 0;
    var sumG = 0;
    var sumB = 0;
    for (var i = 0; i < chosen.length; i += 1) {
      sumR += chosen[i].r;
      sumG += chosen[i].g;
      sumB += chosen[i].b;
    }

    var avgR = clampByte(sumR / chosen.length);
    var avgG = clampByte(sumG / chosen.length);
    var avgB = clampByte(sumB / chosen.length);

    return {
      hex: rgbToHex(avgR, avgG, avgB),
      rgb: { r: avgR, g: avgG, b: avgB },
      lab: rgbToLab(avgR, avgG, avgB),
      pixelCount: pool.length
    };
  }

  function matchNearestTemplates(hex, templates, limit) {
    var rgb = hexToRgb(hex);
    if (!rgb || !Array.isArray(templates)) return [];

    var targetLab = rgbToLab(rgb.r, rgb.g, rgb.b);
    var maxResults = limit || 3;
    var matches = [];

    for (var i = 0; i < templates.length; i += 1) {
      var tpl = templates[i];
      var tplRgb = tpl && hexToRgb(tpl.hex);
      if (!tplRgb) continue;
      var tplLab = rgbToLab(tplRgb.r, tplRgb.g, tplRgb.b);
      matches.push({
        template: tpl,
        deltaE: Number(deltaE00(targetLab, tplLab).toFixed(1))
      });
    }

    matches.sort(function (a, b) {
      return a.deltaE - b.deltaE;
    });
    return matches.slice(0, maxResults);
  }

  var api = {
    hexToRgb: hexToRgb,
    rgbToHex: rgbToHex,
    rgbToLab: rgbToLab,
    deltaE00: deltaE00,
    extractMoodboardPalette: extractMoodboardPalette,
    sampleCleanRoiColor: sampleCleanRoiColor,
    matchNearestTemplates: matchNearestTemplates
  };

  if (root) root.PaletteColorScience = api;
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
})(typeof window !== 'undefined' ? window : globalThis);
