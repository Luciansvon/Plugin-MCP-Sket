(function () {
  'use strict';

  var SPECTRUM = ['#1d4ed8', '#06b6d4', '#22c55e', '#eab308', '#dc2626'];

  function roundRect(ctx, x, y, w, h, r) {
    ctx.beginPath();
    ctx.moveTo(x + r, y);
    ctx.arcTo(x + w, y, x + w, y + h, r);
    ctx.arcTo(x + w, y + h, x, y + h, r);
    ctx.arcTo(x, y + h, x, y, r);
    ctx.arcTo(x, y, x + w, y, r);
    ctx.closePath();
  }

  function captureJpegSnapshot(options) {
    options = options || {};
    var glCanvas = options.canvas;
    var viewport = options.viewport;
    if (!glCanvas || !viewport) return '';

    if (typeof options.syncViewport === 'function') {
      options.syncViewport();
    }
    var w = 1280;
    var h = 720;
    var snap = document.createElement('canvas');
    snap.width = w;
    snap.height = h;
    var ctx = snap.getContext('2d');
    ctx.imageSmoothingEnabled = true;
    ctx.imageSmoothingQuality = 'high';

    ctx.fillStyle = '#f8fafc';
    ctx.fillRect(0, 0, w, h);

    try {
      if (typeof viewport.beginExportRender === 'function') {
        viewport.beginExportRender(1600, 900);
      } else {
        viewport.renderNow();
      }
      var gw = Math.max(1, glCanvas.width);
      var gh = Math.max(1, glCanvas.height);
      var ratio = Math.min((w - 24) / gw, (h - 24) / gh);
      var drawW = gw * ratio;
      var drawH = gh * ratio;
      ctx.drawImage(glCanvas, (w - drawW) * 0.5, (h - drawH) * 0.5, drawW, drawH);
    } finally {
      if (typeof viewport.endExportRender === 'function') {
        viewport.endExportRender();
      }
    }

    // Paint readable legend bar for print/PDF clarity
    var legX = 18;
    var legY = h - 66;
    var legW = 240;
    var legH = 48;
    ctx.save();
    roundRect(ctx, legX, legY, legW, legH, 8);
    ctx.fillStyle = 'rgba(255, 255, 255, 0.92)';
    ctx.fill();
    ctx.strokeStyle = 'rgba(15, 23, 42, 0.16)';
    ctx.lineWidth = 1;
    ctx.stroke();

    ctx.fillStyle = '#0f172a';
    ctx.font = '600 11px "Segoe UI", Arial, sans-serif';
    ctx.fillText(options.legendTitle || 'Tegangan Von Mises (MPa)', legX + 10, legY + 17);

    var stops = options.invert ? SPECTRUM.slice().reverse() : SPECTRUM;
    var grad = ctx.createLinearGradient(legX + 10, legY + 24, legX + legW - 10, legY + 24);
    for (var i = 0; i < stops.length; i++) {
      grad.addColorStop(i / (stops.length - 1), stops[i]);
    }
    roundRect(ctx, legX + 10, legY + 24, legW - 20, 8, 4);
    ctx.fillStyle = grad;
    ctx.fill();

    ctx.fillStyle = '#475569';
    ctx.font = '600 10px "Segoe UI", Arial, sans-serif';
    ctx.fillText(String(options.legendMin != null ? options.legendMin : '0'), legX + 10, legY + 43);
    var maxT = String(options.legendMax != null ? options.legendMax : '0');
    ctx.fillText(maxT, legX + legW - 10 - ctx.measureText(maxT).width, legY + 43);

    var isCrackActive = Boolean(options.showCrackHud || (viewport.isCrackVisible && viewport.isCrackVisible()));
    var isSplitActive = Boolean(options.showSplitHud || (viewport.isFractureSplitActive && viewport.isFractureSplitActive()));
    if (isCrackActive) {
      var crackText = isSplitActive ? '⚠ Ilustrasi retak & patah' : '⚠ Ilustrasi retak';
      var cW = isSplitActive ? 186 : 152;
      var cH = 28;
      var cX = w - 18 - cW;
      var cY = 16;
      roundRect(ctx, cX, cY, cW, cH, 7);
      ctx.fillStyle = 'rgba(254, 242, 242, 0.95)';
      ctx.fill();
      ctx.strokeStyle = 'rgba(220, 38, 38, 0.65)';
      ctx.stroke();
      ctx.fillStyle = '#b91c1c';
      ctx.font = '700 11px "Segoe UI", Arial, sans-serif';
      ctx.fillText(crackText, cX + 12, cY + 18);
    }

    if (options.timelineSummaryLabel) {
      var tW = 290;
      var tH = 30;
      roundRect(ctx, 18, 16, tW, tH, 7);
      ctx.fillStyle = 'rgba(255, 255, 255, 0.92)';
      ctx.fill();
      ctx.strokeStyle = 'rgba(15, 23, 42, 0.16)';
      ctx.stroke();
      ctx.fillStyle = '#0f172a';
      ctx.font = '600 11px "Segoe UI", Arial, sans-serif';
      ctx.fillText(String(options.timelineSummaryLabel).slice(0, 42), 28, 35);
    }
    ctx.restore();

    var dataUrl = snap.toDataURL('image/jpeg', 0.9);
    return dataUrl.replace(/^data:image\/[^;]+;base64,/i, '');
  }

  window.StressTestReportExporter = {
    captureJpegSnapshot: captureJpegSnapshot
  };
})();
