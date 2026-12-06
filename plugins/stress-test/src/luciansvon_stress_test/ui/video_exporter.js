(function () {
  'use strict';

  var CHUNK_BYTES = 262144;
  var SPECTRUM_CSS = ['#1d4ed8', '#06b6d4', '#22c55e', '#eab308', '#dc2626'];

  function pickMime(preferredExt) {
    if (typeof window.MediaRecorder !== 'function') {
      return null;
    }
    var candidates = preferredExt === 'webm'
      ? ['video/webm;codecs=vp9', 'video/webm;codecs=vp8', 'video/webm']
      : ['video/mp4;codecs=avc1.640028', 'video/webm;codecs=vp9', 'video/mp4', 'video/webm;codecs=vp8', 'video/webm'];
    for (var i = 0; i < candidates.length; i++) {
      if (typeof MediaRecorder.isTypeSupported !== 'function' || MediaRecorder.isTypeSupported(candidates[i])) {
        return candidates[i];
      }
    }
    return '';
  }

  function uint8ToBase64(bytes) {
    var parts = [];
    var step = 0x8000;
    for (var i = 0; i < bytes.length; i += step) {
      parts.push(String.fromCharCode.apply(null, bytes.subarray(i, i + step)));
    }
    return window.btoa(parts.join(''));
  }

  function roundRect(ctx, x, y, w, h, r) {
    ctx.beginPath();
    ctx.moveTo(x + r, y);
    ctx.arcTo(x + w, y, x + w, y + h, r);
    ctx.arcTo(x + w, y + h, x, y + h, r);
    ctx.arcTo(x, y + h, x, y, r);
    ctx.arcTo(x, y, x + w, y, r);
    ctx.closePath();
  }

  function drawHud(ctx, width, height, meta, frameInfo) {
    var info = (typeof frameInfo === 'object' && frameInfo !== null)
      ? frameInfo
      : { loadFactor: Number(frameInfo || 0), timelinePoint: null, isCrackActive: false };
    var loadFactor = Number(info.loadFactor != null ? info.loadFactor : 1.0);
    var pt = info.timelinePoint || null;
    var isCrackActive = Boolean(info.isCrackActive);
    var isSplitActive = Boolean(info.isSplitActive);

    var pad = Math.round(width * 0.018);
    var isDark = Boolean(meta.dark);
    var cardBg = isDark ? 'rgba(20, 26, 38, 0.86)' : 'rgba(255, 255, 255, 0.88)';
    var cardBorder = isDark ? 'rgba(255, 255, 255, 0.14)' : 'rgba(15, 23, 42, 0.12)';
    var textMain = isDark ? '#f1f5f9' : '#0f172a';
    var textMuted = isDark ? '#94a3b8' : '#475569';
    var scale = width / 1280;

    // Top-left metadata badge
    var leftW = Math.round(360 * scale);
    var leftH = Math.round(62 * scale);
    ctx.save();
    roundRect(ctx, pad, pad, leftW, leftH, Math.round(12 * scale));
    ctx.fillStyle = cardBg;
    ctx.fill();
    ctx.strokeStyle = cardBorder;
    ctx.lineWidth = Math.max(1, scale);
    ctx.stroke();

    ctx.fillStyle = textMain;
    ctx.font = '700 ' + Math.round(15 * scale) + 'px "Segoe UI", sans-serif';
    ctx.fillText((meta.partName || 'StressTest Studio').slice(0, 32), pad + Math.round(14 * scale), pad + Math.round(25 * scale));
    ctx.fillStyle = textMuted;
    ctx.font = '600 ' + Math.round(12 * scale) + 'px "Segoe UI", sans-serif';
    ctx.fillText((meta.subline || 'Simulasi FEA 3D · Gmsh + CalculiX').slice(0, 46), pad + Math.round(14 * scale), pad + Math.round(46 * scale));

    // Top-right result summary + live load % or lifetime HUD
    var isTimeline = meta.simMode === 'timeline' && pt;
    var rightW = Math.round((isTimeline ? 330 : 290) * scale);
    var rightH = Math.round((isTimeline ? 114 : 96) * scale);
    var rightX = width - pad - rightW;
    roundRect(ctx, rightX, pad, rightW, rightH, Math.round(12 * scale));
    ctx.fillStyle = cardBg;
    ctx.fill();
    ctx.strokeStyle = cardBorder;
    ctx.stroke();

    var effSf = Number(meta.safetyFactor || 0);
    if (isTimeline) {
      if (pt.effective_safety_factor != null) {
        effSf = Number(pt.effective_safety_factor);
      } else if (pt.strength_factor != null) {
        effSf = effSf * Number(pt.strength_factor);
      }
    } else if (loadFactor > 0.005) {
      effSf = effSf / loadFactor;
    } else {
      effSf = 999.0;
    }
    var isAman = effSf >= 1.0 && !isCrackActive;
    ctx.fillStyle = isAman ? '#10b981' : '#ef4444';
    ctx.font = '700 ' + Math.round(14 * scale) + 'px "Segoe UI", sans-serif';
    var sfLabel = effSf >= 99 ? '>99×' : (effSf.toFixed(2) + '×');
    ctx.fillText(
      (isAman ? 'AMAN DIPAKAI' : 'TIDAK KUAT') + ' · Cadangan ' + sfLabel,
      rightX + Math.round(14 * scale),
      pad + Math.round(25 * scale)
    );

    var creep = (isTimeline && pt.creep_multiplier != null) ? Number(pt.creep_multiplier) : 1.0;
    var curVm = (Number(meta.maxVm || 0) * loadFactor).toFixed(2);
    var curDisp = (isTimeline && pt.estimated_disp_mm != null)
      ? Number(pt.estimated_disp_mm).toFixed(2)
      : (Number(meta.maxDisp || 0) * loadFactor * creep).toFixed(2);
    ctx.fillStyle = textMain;
    ctx.font = '600 ' + Math.round(13 * scale) + 'px "Segoe UI", sans-serif';

    if (isTimeline) {
      var wearPct = pt.damage_percent != null
        ? Math.round(Number(pt.damage_percent))
        : (pt.degradation_percent != null
          ? Math.round(Number(pt.degradation_percent))
          : (pt.wear_percent != null ? Math.round(Number(pt.wear_percent)) : Math.max(0, Math.round((1 - Number(pt.strength_factor || 1)) * 100))));
      ctx.fillText(
        'Estimasi umur pakai: ' + (meta.safeYearsLabel || '—'),
        rightX + Math.round(14 * scale),
        pad + Math.round(49 * scale)
      );
      ctx.fillText(
        (pt.label || 'Garis Waktu') + ' · Pengikisan ' + wearPct + '%',
        rightX + Math.round(14 * scale),
        pad + Math.round(72 * scale)
      );
      ctx.fillStyle = textMuted;
      ctx.font = '600 ' + Math.round(12 * scale) + 'px "Segoe UI", sans-serif';
      ctx.fillText(
        'Tegangan ' + curVm + ' MPa · Lendutan ' + curDisp + ' mm',
        rightX + Math.round(14 * scale),
        pad + Math.round(95 * scale)
      );
    } else {
      ctx.fillText('Tegangan: ' + curVm + ' MPa', rightX + Math.round(14 * scale), pad + Math.round(49 * scale));
      ctx.fillText('Lendutan: ' + curDisp + ' mm · Beban ' + Math.round(loadFactor * 100) + '%', rightX + Math.round(14 * scale), pad + Math.round(72 * scale));
    }

    if (isCrackActive) {
      var crackLabel = isSplitActive ? '⚠ Ilustrasi retak & patah' : '⚠ Ilustrasi retak';
      var crackW = Math.round((isSplitActive ? 228 : 184) * scale);
      var crackH = Math.round(32 * scale);
      var crackX = width - pad - crackW;
      var crackY = pad + rightH + Math.round(8 * scale);
      roundRect(ctx, crackX, crackY, crackW, crackH, Math.round(8 * scale));
      ctx.fillStyle = isDark ? 'rgba(185, 28, 28, 0.90)' : 'rgba(254, 242, 242, 0.95)';
      ctx.fill();
      ctx.strokeStyle = 'rgba(239, 68, 68, 0.85)';
      ctx.stroke();
      ctx.fillStyle = isDark ? '#fecaca' : '#b91c1c';
      ctx.font = '700 ' + Math.round(13 * scale) + 'px "Segoe UI", sans-serif';
      ctx.fillText(crackLabel, crackX + Math.round(14 * scale), crackY + Math.round(21 * scale));
    }

    // Bottom-left color spectrum legend
    var legW = Math.round(270 * scale);
    var legH = Math.round(62 * scale);
    var legY = height - pad - legH;
    roundRect(ctx, pad, legY, legW, legH, Math.round(12 * scale));
    ctx.fillStyle = cardBg;
    ctx.fill();
    ctx.strokeStyle = cardBorder;
    ctx.stroke();

    ctx.fillStyle = textMain;
    ctx.font = '600 ' + Math.round(12 * scale) + 'px "Segoe UI", sans-serif';
    ctx.fillText(meta.legendTitle || 'Tegangan Von Mises (MPa)', pad + Math.round(12 * scale), legY + Math.round(21 * scale));

    var barX = pad + Math.round(12 * scale);
    var barY = legY + Math.round(30 * scale);
    var barW = legW - Math.round(24 * scale);
    var barH = Math.round(10 * scale);
    var grad = ctx.createLinearGradient(barX, barY, barX + barW, barY);
    var stops = meta.invert ? SPECTRUM_CSS.slice().reverse() : SPECTRUM_CSS;
    for (var s = 0; s < stops.length; s++) {
      grad.addColorStop(s / (stops.length - 1), stops[s]);
    }
    roundRect(ctx, barX, barY, barW, barH, Math.round(5 * scale));
    ctx.fillStyle = grad;
    ctx.fill();

    ctx.fillStyle = textMuted;
    ctx.font = '600 ' + Math.round(11 * scale) + 'px "Segoe UI", sans-serif';
    ctx.fillText(String(meta.legendMin != null ? meta.legendMin : '0'), barX, legY + Math.round(54 * scale));
    var maxText = String(meta.legendMax != null ? meta.legendMax : '0');
    var mWidth = ctx.measureText(maxText).width;
    ctx.fillText(maxText, barX + barW - mWidth, legY + Math.round(54 * scale));
    ctx.restore();
  }

  function paintCompositeFrame(compCtx, glCanvas, width, height, meta, frameInfo) {
    compCtx.fillStyle = meta.dark ? '#141925' : '#e6ecf4';
    compCtx.fillRect(0, 0, width, height);
    compCtx.imageSmoothingEnabled = true;
    compCtx.imageSmoothingQuality = 'high';

    var gw = Math.max(1, glCanvas.width);
    var gh = Math.max(1, glCanvas.height);
    if (gw === width && gh === height) {
      compCtx.drawImage(glCanvas, 0, 0, width, height);
    } else {
      var ratio = Math.min(width / gw, height / gh);
      var drawW = gw * ratio;
      var drawH = gh * ratio;
      var dx = (width - drawW) * 0.5;
      var dy = (height - drawH) * 0.5;
      compCtx.drawImage(glCanvas, dx, dy, drawW, drawH);
    }

    drawHud(compCtx, width, height, meta, frameInfo);
  }

  function recordVideo(options) {
    options = options || {};
    var viewport = options.viewport;
    var glCanvas = options.canvas;
    var durationSec = Math.max(0.25, Number(options.durationSec || 6));
    var width = Number(options.width || 1280);
    var height = Number(options.height || 720);
    var preferredExt = options.preferredExt === 'webm' ? 'webm' : 'mp4';
    var meta = options.meta || {};
    var onProgress = options.onProgress || function () {};
    var onCancelRef = options.onCancelRef || function () {};

    var mime = pickMime(preferredExt);
    if (mime === null) {
      return Promise.reject(new Error('Peramban WebView2 tidak mendukung perekaman video.'));
    }

    var compCanvas = document.createElement('canvas');
    compCanvas.width = width;
    compCanvas.height = height;
    var compCtx = compCanvas.getContext('2d');
    if (typeof compCanvas.captureStream !== 'function') {
      return Promise.reject(new Error('captureStream tidak didukung pada kanvas ini.'));
    }

    var savedLoadFactor = viewport.getLoadFactor();
    var savedSimMode = meta.simMode === 'timeline' ? 'timeline' : 'load_ramp';
    var savedTimePoint = meta.activeTimelinePoint || null;
    var timelinePoints = Array.isArray(meta.timelinePoints) ? meta.timelinePoints : [];
    var isTimelineMode = savedSimMode === 'timeline' && timelinePoints.length > 0;

    viewport.setPlaying(false);
    if (typeof viewport.beginExportRender === 'function') {
      viewport.beginExportRender(width, height);
    }
    if (isTimelineMode && viewport.setSimMode && viewport.setTimeState) {
      viewport.setSimMode('timeline');
      viewport.setTimeState(timelinePoints[0]);
    } else {
      viewport.setLoadFactor(0.0);
    }
    viewport.renderNow();
    var initCrack = Boolean(viewport.isCrackVisible && viewport.isCrackVisible());
    var initSplit = Boolean(viewport.isFractureSplitActive && viewport.isFractureSplitActive());
    paintCompositeFrame(compCtx, glCanvas, width, height, meta, {
      loadFactor: isTimelineMode ? (timelinePoints[0].load_factor != null ? timelinePoints[0].load_factor : 1.0) : 0.0,
      timelinePoint: isTimelineMode ? timelinePoints[0] : null,
      isCrackActive: initCrack,
      isSplitActive: initSplit
    });

    var stream = compCanvas.captureStream(30);
    var videoTrack = stream.getVideoTracks ? stream.getVideoTracks()[0] : null;
    var recorderOpts = { videoBitsPerSecond: width >= 1920 ? 20000000 : 12000000 };
    if (mime) recorderOpts.mimeType = mime;

    var recorder = new MediaRecorder(stream, recorderOpts);
    var recordedChunks = [];
    var cancelled = false;
    var timerId = 0;

    function pushTrackFrame() {
      if (videoTrack && typeof videoTrack.requestFrame === 'function') {
        try {
          videoTrack.requestFrame();
        } catch (err) {
          // Ignore browsers where requestFrame is unsupported when fps > 0.
        }
      }
    }

    return new Promise(function (resolve, reject) {
      function cleanup(restoreState) {
        if (timerId) {
          window.clearInterval(timerId);
          timerId = 0;
        }
        stream.getTracks().forEach(function (t) { t.stop(); });
        if (restoreState) {
          if (typeof viewport.endExportRender === 'function') viewport.endExportRender();
          if (viewport.setSimMode) viewport.setSimMode(savedSimMode);
          if (viewport.setTimeState) viewport.setTimeState(savedTimePoint);
          viewport.setLoadFactor(savedLoadFactor);
          viewport.renderNow();
        }
      }

      onCancelRef(function () {
        cancelled = true;
        try {
          if (recorder.state !== 'inactive') recorder.stop();
        } catch (err) {
          // Ignore stop errors.
        }
        cleanup(true);
        reject(new Error('Ekspor video dibatalkan.'));
      });

      recorder.ondataavailable = function (ev) {
        if (ev.data && ev.data.size > 0) {
          recordedChunks.push(ev.data);
        }
      };

      recorder.onerror = function () {
        cleanup(true);
        reject(new Error('Terjadi galat saat merekam cuplikan video.'));
      };

      recorder.onstop = function () {
        cleanup(true);
        if (cancelled) return;
        var outMime = (recorder.mimeType || mime || 'video/mp4').toLowerCase();
        var blob = new Blob(recordedChunks, { type: outMime });
        if (blob.size <= 0) {
          reject(new Error('Berkas video yang terekam kosong (0 byte).'));
          return;
        }
        var sourceExt = outMime.indexOf('mp4') >= 0 ? 'mp4' : 'webm';
        resolve({ blob: blob, mimeType: outMime, sourceExt: sourceExt });
      };

      pushTrackFrame();

      // Give Chromium captureStream one tick to initialize track dimensions before starting MediaRecorder.
      window.setTimeout(function () {
        if (cancelled) return;
        paintCompositeFrame(compCtx, glCanvas, width, height, meta, {
          loadFactor: isTimelineMode ? (timelinePoints[0].load_factor != null ? timelinePoints[0].load_factor : 1.0) : 0.0,
          timelinePoint: isTimelineMode ? timelinePoints[0] : null,
          isCrackActive: initCrack
        });
        pushTrackFrame();
        try {
          recorder.start(250);
        } catch (startErr) {
          cleanup(true);
          reject(startErr);
          return;
        }
        var startMs = performance.now();
        var totalMs = durationSec * 1000.0;
        var paintedFrames = 0;

        timerId = window.setInterval(function () {
          if (cancelled) return;
          var elapsed = performance.now() - startMs;
          var p = Math.min(1.0, elapsed / totalMs);
          var curLoad = 1.0;
          var curPt = null;

          if (isTimelineMode) {
            var idx = Math.min(timelinePoints.length - 1, Math.floor(p * timelinePoints.length));
            curPt = timelinePoints[idx];
            curLoad = curPt && curPt.load_factor != null ? Number(curPt.load_factor) : 1.0;
            if (viewport.setTimeState) viewport.setTimeState(curPt);
          } else {
            curLoad = 0.5 - 0.5 * Math.cos(p * Math.PI * 2.0);
            viewport.setLoadFactor(curLoad);
          }
          viewport.renderNow();
          var crackNow = Boolean(viewport.isCrackVisible && viewport.isCrackVisible());
          var splitNow = Boolean(viewport.isFractureSplitActive && viewport.isFractureSplitActive());
          paintCompositeFrame(compCtx, glCanvas, width, height, meta, {
            loadFactor: curLoad,
            timelinePoint: curPt,
            isCrackActive: crackNow,
            isSplitActive: splitNow
          });
          pushTrackFrame();
          paintedFrames += 1;
          onProgress(p, 'Merekam cuplikan ' + Math.round(p * 100) + '%...');

          if (p >= 1.0 && paintedFrames >= 8) {
            window.clearInterval(timerId);
            timerId = 0;
            try {
              if (typeof recorder.requestData === 'function' && recorder.state === 'recording') {
                recorder.requestData();
              }
            } catch (reqErr) {
              // Ignore browsers that reject requestData right before stop.
            }
            window.setTimeout(function () {
              if (cancelled) return;
              try {
                if (recorder.state !== 'inactive') {
                  recorder.stop();
                }
              } catch (stopErr) {
                cleanup(true);
                reject(stopErr);
              }
            }, 220);
          }
        }, 33);
      }, 90);
    });
  }

  function exportFrameSequence(options) {
    options = options || {};
    var viewport = options.viewport;
    var glCanvas = options.canvas;
    var uploader = options.uploader;
    var durationSec = Math.max(0.25, Number(options.durationSec || 6));
    var fps = Math.max(15, Math.min(60, Number(options.fps || 30)));
    var width = Number(options.width || 1920);
    var height = Number(options.height || 1080);
    var preferredExt = options.preferredExt === 'webm' ? 'webm' : 'mp4';
    var suggestedName = options.suggestedName || ('stresstest_simulasi.' + preferredExt);
    var meta = options.meta || {};
    var onProgress = options.onProgress || function () {};
    var onCancelRef = options.onCancelRef || function () {};

    if (!uploader || typeof uploader.beginSession !== 'function') {
      return Promise.reject(new Error('Penghubung ekspor video belum siap.'));
    }

    var fallbackMime = pickMime(preferredExt);
    var fallbackSourceExt = (fallbackMime && fallbackMime.toLowerCase().indexOf('mp4') >= 0) ? 'mp4' : 'webm';
    var cancelled = false;
    var activeSessionId = null;

    onCancelRef(function () {
      cancelled = true;
      if (activeSessionId) uploader.cancelSession(activeSessionId);
    });

    return uploader.beginSession({
      mode: 'frames',
      fps: fps,
      width: width,
      height: height,
      suggested_name: suggestedName,
      preferred_ext: preferredExt,
      source_ext: fallbackSourceExt,
      mime_type: fallbackMime || ''
    }).then(function (sessionRes) {
      if (!sessionRes || !sessionRes.ok) {
        throw new Error((sessionRes && sessionRes.message) || 'Gagal memulai sesi ekspor video.');
      }
      if (sessionRes.cancelled) {
        return { ok: true, cancelled: true, result: sessionRes };
      }
      if (cancelled) {
        uploader.cancelSession(sessionRes.session_id);
        throw new Error('Ekspor video dibatalkan.');
      }

      activeSessionId = sessionRes.session_id;
      if (sessionRes.mode !== 'frames') {
        var innerCancel = null;
        onCancelRef(function () {
          cancelled = true;
          if (innerCancel) innerCancel();
          uploader.cancelSession(activeSessionId);
        });
        return recordVideo({
          viewport: viewport,
          canvas: glCanvas,
          durationSec: durationSec,
          width: width,
          height: height,
          preferredExt: preferredExt,
          meta: meta,
          onProgress: function (p, msg) { onProgress(0.05 + p * 0.70, msg); },
          onCancelRef: function (fn) { innerCancel = fn; }
        }).then(function (rec) {
          onProgress(0.80, 'Menyimpan rekaman ke disk...');
          return uploader.uploadBlobToSession(activeSessionId, rec.blob, function (upFrac, msg) {
            onProgress(0.80 + upFrac * 0.18, msg);
          }).then(function (done) {
            return { mode: 'blob', blobBytes: rec.blob.size, sourceExt: rec.sourceExt, mimeType: rec.mimeType, result: done };
          });
        });
      }

      var compCanvas = document.createElement('canvas');
      compCanvas.width = width;
      compCanvas.height = height;
      var compCtx = compCanvas.getContext('2d');

      var savedLoadFactor = viewport.getLoadFactor();
      var savedSimMode = meta.simMode === 'timeline' ? 'timeline' : 'load_ramp';
      var savedTimePoint = meta.activeTimelinePoint || null;
      var timelinePoints = Array.isArray(meta.timelinePoints) ? meta.timelinePoints : [];
      var isTimelineMode = savedSimMode === 'timeline' && timelinePoints.length > 0;
      var totalFrames = Math.max(15, Math.round(durationSec * fps));

      function restoreViewport() {
        if (typeof viewport.endExportRender === 'function') viewport.endExportRender();
        if (viewport.setSimMode) viewport.setSimMode(savedSimMode);
        if (viewport.setTimeState) viewport.setTimeState(savedTimePoint);
        viewport.setLoadFactor(savedLoadFactor);
        viewport.renderNow();
      }

      viewport.setPlaying(false);
      if (viewport.setSimMode) viewport.setSimMode(isTimelineMode ? 'timeline' : 'load_ramp');
      if (typeof viewport.beginExportRender === 'function') {
        viewport.beginExportRender(width, height);
      }

      var f = 0;
      function pumpNextFrame() {
        if (cancelled) {
          uploader.cancelSession(activeSessionId);
          restoreViewport();
          return Promise.reject(new Error('Ekspor video dibatalkan.'));
        }
        if (f >= totalFrames) {
          restoreViewport();
          onProgress(0.92, 'Menyatukan video Full HD (FFmpeg)...');
          return uploader.finishSession(activeSessionId).then(function (done) {
            return { mode: 'frames', frameCount: totalFrames, width: width, height: height, result: done };
          });
        }

        var p = f / Math.max(1, totalFrames - 1);
        var curLoad = 1.0;
        var curPt = null;
        if (isTimelineMode) {
          var idx = Math.min(timelinePoints.length - 1, Math.floor((f / totalFrames) * timelinePoints.length));
          curPt = timelinePoints[idx];
          curLoad = curPt && curPt.load_factor != null ? Number(curPt.load_factor) : 1.0;
          if (viewport.setTimeState) viewport.setTimeState(curPt);
        } else {
          curLoad = 0.5 - 0.5 * Math.cos(p * Math.PI * 2.0);
          viewport.setLoadFactor(curLoad);
        }

        viewport.renderNow();
        var crackNow = Boolean(viewport.isCrackVisible && viewport.isCrackVisible());
        var splitNow = Boolean(viewport.isFractureSplitActive && viewport.isFractureSplitActive());
        paintCompositeFrame(compCtx, glCanvas, width, height, meta, {
          loadFactor: curLoad,
          timelinePoint: curPt,
          isCrackActive: crackNow,
          isSplitActive: splitNow
        });

        var dataUrl = compCanvas.toDataURL('image/jpeg', 0.95);
        var b64 = dataUrl.replace(/^data:image\/[^;]+;base64,/i, '');
        var frameIdx = f;
        f += 1;
        onProgress(0.05 + (f / totalFrames) * 0.85, 'Merender frame jernih ' + f + '/' + totalFrames + '...');

        return uploader.sendFrame(activeSessionId, frameIdx, b64).then(function () {
          if (f % 2 === 0) {
            return new Promise(function (resolve) { window.setTimeout(resolve, 0); }).then(pumpNextFrame);
          }
          return pumpNextFrame();
        });
      }

      return pumpNextFrame().catch(function (err) {
        restoreViewport();
        throw err;
      });
    });
  }

  function createSessionUploader(bridgeCall) {
    var pendingSession = null;
    var pendingAck = null;
    var pendingFrameAck = null;
    var pendingDone = null;

    function resolveWaiter(holder, payload) {
      if (holder) holder(payload);
    }

    function sendAndWait(fnName, payload, assignWaiter) {
      return new Promise(function (resolve) {
        assignWaiter(resolve);
        bridgeCall(fnName, JSON.stringify(payload));
      });
    }

    function beginSession(meta) {
      return sendAndWait('video_export_start', meta, function (resFn) {
        pendingSession = resFn;
      });
    }

    function sendFrame(sessionId, index, b64) {
      return sendAndWait('video_export_frame', {
        session_id: sessionId,
        index: index,
        data_b64: b64
      }, function (resFn) {
        pendingFrameAck = resFn;
      }).then(function (ack) {
        if (!ack || !ack.ok) {
          bridgeCall('video_export_cancel', JSON.stringify({ session_id: sessionId }));
          throw new Error((ack && (ack.error || ack.message)) || 'Gagal menulis frame video.');
        }
        return ack;
      });
    }

    function finishSession(sessionId) {
      return sendAndWait('video_export_finish', { session_id: sessionId }, function (resFn) {
        pendingDone = resFn;
      });
    }

    function cancelSession(sessionId) {
      if (sessionId) bridgeCall('video_export_cancel', JSON.stringify({ session_id: sessionId }));
    }

    function uploadBlobToSession(sid, blob, onProgress) {
      return blob.arrayBuffer().then(function (buf) {
        var bytes = new Uint8Array(buf);
        var totalChunks = Math.max(1, Math.ceil(bytes.length / CHUNK_BYTES));

        function sendNext(idx) {
          if (idx >= totalChunks) {
            return finishSession(sid);
          }
          var slice = bytes.subarray(idx * CHUNK_BYTES, Math.min(bytes.length, (idx + 1) * CHUNK_BYTES));
          var b64 = uint8ToBase64(slice);
          onProgress((idx + 1) / totalChunks, 'Menyimpan ke disk (' + (idx + 1) + '/' + totalChunks + ')...');
          return sendAndWait('video_export_chunk', { session_id: sid, index: idx, data_b64: b64 }, function (resFn) {
            pendingAck = resFn;
          }).then(function (ack) {
            if (!ack || !ack.ok) {
              cancelSession(sid);
              throw new Error((ack && (ack.error || ack.message)) || 'Gagal menulis potongan video.');
            }
            return sendNext(idx + 1);
          });
        }

        return sendNext(0);
      });
    }

    return {
      handleSessionReply: function (res) {
        var r = pendingSession;
        pendingSession = null;
        resolveWaiter(r, res);
      },
      handleChunkAck: function (res) {
        var r = pendingAck;
        pendingAck = null;
        resolveWaiter(r, res);
      },
      handleFrameAck: function (res) {
        var r = pendingFrameAck;
        pendingFrameAck = null;
        resolveWaiter(r, res);
      },
      handleDoneReply: function (res) {
        var r = pendingDone;
        pendingDone = null;
        resolveWaiter(r, res);
      },
      beginSession: beginSession,
      sendFrame: sendFrame,
      finishSession: finishSession,
      cancelSession: cancelSession,
      uploadBlobToSession: uploadBlobToSession,
      uploadBlob: function (blob, startMeta, onProgress) {
        return blob.arrayBuffer().then(function (buf) {
          var bytes = new Uint8Array(buf);
          var meta = Object.assign({}, startMeta, { total_bytes: bytes.byteLength });
          return beginSession(meta).then(function (sessionRes) {
            if (!sessionRes || !sessionRes.ok) {
              throw new Error((sessionRes && sessionRes.message) || 'Gagal memulai ekspor video.');
            }
            if (sessionRes.cancelled) {
              return { ok: true, cancelled: true, message: 'Ekspor video dibatalkan.' };
            }
            return uploadBlobToSession(sessionRes.session_id, blob, onProgress);
          });
        });
      }
    };
  }

  window.StressTestVideoExporter = {
    recordVideo: recordVideo,
    exportFrameSequence: exportFrameSequence,
    createUploader: createSessionUploader,
    pickMime: pickMime
  };
})();
