(function () {
  'use strict';

  var THEME_KEY = 'luciansvon_stresstest_theme';
  var GRAVITY = 9.80665;
  var ROOT_DOC = document.documentElement;
  var toggle = document.getElementById('theme-toggle');
  var sourcePill = document.getElementById('studio-source-pill');
  var btnImportSketchUp = document.getElementById('btn-import-sketchup');
  var btnImportStl = document.getElementById('btn-import-stl');
  var btnEmptyImportSu = document.getElementById('btn-empty-import-su');
  var btnEmptyImportStl = document.getElementById('btn-empty-import-stl');

  var stepTabs = Array.prototype.slice.call(document.querySelectorAll('.step-tab'));
  var stepPanes = {
    '1': document.getElementById('pane-step-1'),
    '2': document.getElementById('pane-step-2'),
    '3': document.getElementById('pane-step-3')
  };
  var inspectorScroll = document.querySelector('.inspector-scroll');
  var btnNextStep2 = document.getElementById('btn-next-step-2');

  var canvas = document.getElementById('studio-canvas');
  var camButtons = Array.prototype.slice.call(document.querySelectorAll('[data-cam]'));
  var hudStatusPill = document.getElementById('hud-status-pill');
  var hudMetricsPill = document.getElementById('hud-metrics-pill');
  var hudCrackPill = document.getElementById('hud-crack-pill');
  var viewportPickBanner = document.getElementById('viewport-pick-banner');
  var viewportPickText = document.getElementById('viewport-pick-text');
  var btnPickCancel = document.getElementById('btn-pick-cancel');
  var viewportBusyPill = document.getElementById('viewport-busy-pill');
  var viewportBusyText = document.getElementById('viewport-busy-text');
  var viewportEmpty = document.getElementById('viewport-empty');
  var viewportImportOverlay = document.getElementById('viewport-import-overlay');
  var importProgressTitle = document.getElementById('import-progress-title');
  var importProgressPercent = document.getElementById('import-progress-percent');
  var importProgressFill = document.getElementById('import-progress-fill');
  var importProgressDetail = document.getElementById('import-progress-detail');
  var btnCancelImport = document.getElementById('btn-cancel-import');
  var viewportErrorBanner = document.getElementById('viewport-error-banner');
  var viewportErrorText = document.getElementById('viewport-error-text');
  var btnDismissError = document.getElementById('btn-dismiss-error');
  var viewportLegendCard = document.getElementById('viewport-legend-card');
  var vpLegendTitle = document.getElementById('vp-legend-title');
  var vpLegendGradient = document.getElementById('vp-legend-gradient');
  var vpLegendMin = document.getElementById('vp-legend-min');
  var vpLegendMax = document.getElementById('vp-legend-max');

  var solverBanner = document.getElementById('solver-banner');
  var solverBannerTitle = document.getElementById('solver-banner-title');
  var solverBannerDesc = document.getElementById('solver-banner-desc');
  var btnInstallSolver = document.getElementById('btn-install-solver');

  var badge = document.getElementById('obj-badge');
  var dimCard = document.getElementById('dim-card');
  var emptyCard = document.getElementById('empty-card');
  var emptyTitle = document.getElementById('empty-title');
  var emptyHint = document.getElementById('empty-hint');
  var valPanjang = document.getElementById('val-panjang');
  var valLebar = document.getElementById('val-lebar');
  var valTebal = document.getElementById('val-tebal');

  var renameBlock = document.getElementById('rename-block');
  var inpPartName = document.getElementById('inp-part-name');
  var btnSaveName = document.getElementById('btn-save-name');
  var btnScopeAll = document.getElementById('btn-scope-all');
  var btnScopeSelected = document.getElementById('btn-scope-selected');
  var renameMeta = document.getElementById('rename-meta');
  var namingNotice = document.getElementById('naming-notice');
  var partsDrawer = document.getElementById('parts-drawer');
  var partsCountPill = document.getElementById('parts-count-pill');
  var partsUnnamedPill = document.getElementById('parts-unnamed-pill');
  var partsSelectedInfo = document.getElementById('parts-selected-info');
  var btnSelectAll = document.getElementById('btn-select-all');
  var btnClearSelect = document.getElementById('btn-clear-select');
  var btnOrganizeDupes = document.getElementById('btn-organize-dupes');
  var btnAutoNameAll = document.getElementById('btn-auto-name-all');
  var partsList = document.getElementById('parts-list');
  var partsEmpty = document.getElementById('parts-empty');

  var btnOpenMaterialLib = document.getElementById('btn-open-material-lib');
  var singleMaterialWrap = document.getElementById('single-material-wrap');
  var selMaterial = document.getElementById('sel-material');
  var materialSpec = document.getElementById('material-spec');
  var woodGrainWrap = document.getElementById('wood-grain-wrap');
  var selGrainDirection = document.getElementById('sel-grain-direction');
  var assemblyPartsCard = document.getElementById('assembly-parts-card');
  var assemblyPartsPill = document.getElementById('assembly-parts-pill');
  var selAllPartMaterials = document.getElementById('sel-all-part-materials');
  var btnApplyAllMaterials = document.getElementById('btn-apply-all-materials');
  var assemblyPartsList = document.getElementById('assembly-parts-list');

  var jointsDrawer = document.getElementById('joints-drawer');
  var jointsCountPill = document.getElementById('joints-count-pill');
  var connectivityPill = document.getElementById('connectivity-pill');
  var connectivityWarning = document.getElementById('connectivity-warning');
  var inpJointTolerance = document.getElementById('inp-joint-tolerance');
  var jointToleranceVal = document.getElementById('joint-tolerance-val');
  var btnManualJoint = document.getElementById('btn-manual-joint');
  var bulkJointsBar = document.getElementById('bulk-joints-bar');
  var selAllJointModes = document.getElementById('sel-all-joint-modes');
  var btnApplyAllJoints = document.getElementById('btn-apply-all-joints');
  var jointsList = document.getElementById('joints-list');
  var jointsEmpty = document.getElementById('joints-empty');

  var btnUnitKg = document.getElementById('btn-unit-kg');
  var btnUnitN = document.getElementById('btn-unit-n');
  var lblForceLabel = document.getElementById('lbl-force-label');
  var inpForce = document.getElementById('inp-force');
  var forceUnitBadge = document.getElementById('force-unit-badge');
  var forceEquivNote = document.getElementById('force-equiv-note');
  var loadNewForceHint = document.getElementById('load-new-force-hint');
  var presetChipBtns = Array.prototype.slice.call(document.querySelectorAll('.preset-chip-btn[data-force-kg]'));
  var selLoadDirection = document.getElementById('sel-load-direction');
  var supportStatus = document.getElementById('support-status');
  var loadStatus = document.getElementById('load-status');
  var supportPicksList = document.getElementById('support-picks-list');
  var loadPicksList = document.getElementById('load-picks-list');
  var loadTotalBar = document.getElementById('load-total-bar');
  var loadTotalText = document.getElementById('load-total-text');
  var btnApplyAllLoadForce = document.getElementById('btn-apply-all-load-force');
  var btnPickSupport = document.getElementById('btn-pick-support');
  var btnPickLoad = document.getElementById('btn-pick-load');
  var btnPickSupportSu = document.getElementById('btn-pick-support-su');
  var btnPickLoadSu = document.getElementById('btn-pick-load-su');
  var btnClearPicks = document.getElementById('btn-clear-picks');
  var overlapNotice = document.getElementById('overlap-notice');

  var resultEmptyCard = document.getElementById('result-empty-card');
  var resultStaleBanner = document.getElementById('result-stale-banner');
  var studioUnitBanner = document.getElementById('studio-unit-banner');
  var resultVerdictCard = document.getElementById('result-verdict-card');
  var resultVerdictBadge = document.getElementById('result-verdict-badge');
  var resultVerdictText = document.getElementById('result-verdict-text');
  var resultMetricsGrid = document.getElementById('result-metrics-grid');
  var resMaxDisp = document.getElementById('res-max-disp');
  var resDispPill = document.getElementById('res-disp-pill');
  var resSfMain = document.getElementById('res-sf-main');
  var resSfPill = document.getElementById('res-sf-pill');
  var resCriticalBanner = document.getElementById('res-critical-banner');
  var resSharpCornerNote = document.getElementById('res-sharp-corner-note');
  var partsResultCard = document.getElementById('parts-result-card');
  var partsResultPill = document.getElementById('parts-result-pill');
  var partsResultList = document.getElementById('parts-result-list');
  var techDetailsDrawer = document.getElementById('tech-details-drawer');
  var resMaxVm = document.getElementById('res-max-vm');
  var rowP98Vm = document.getElementById('row-p98-vm');
  var resP98Vm = document.getElementById('res-p98-vm');
  var resVmPill = document.getElementById('res-vm-pill');
  var rowBucklingSf = document.getElementById('row-buckling-sf');
  var resBucklingSf = document.getElementById('res-buckling-sf');
  var rowJointSf = document.getElementById('row-joint-sf');
  var resJointSf = document.getElementById('res-joint-sf');
  var resEqErr = document.getElementById('res-eq-err');
  var resSolverMeta = document.getElementById('res-solver-meta');

  var vizCard = document.getElementById('viz-card');
  var chkOverlayVisible = document.getElementById('chk-overlay-visible');
  var btnClearOverlay = document.getElementById('btn-clear-overlay');
  var btnToggleGhost = document.getElementById('btn-toggle-ghost');
  var metricButtons = Array.prototype.slice.call(document.querySelectorAll('[data-metric]'));
  var scaleButtons = Array.prototype.slice.call(document.querySelectorAll('[data-scale]'));

  var btnModeLoadRamp = document.getElementById('btn-mode-load-ramp');
  var btnModeTimeline = document.getElementById('btn-mode-timeline');
  var lifetimeControls = document.getElementById('lifetime-controls');
  var selLifetimeUsage = document.getElementById('sel-lifetime-usage');
  var selLifetimeIntensity = document.getElementById('sel-lifetime-intensity');
  var selLifetimeEnv = document.getElementById('sel-lifetime-env');
  var simRow = document.getElementById('sim-row');
  var simSlider = document.getElementById('sim-slider');
  var simPercent = document.getElementById('sim-percent');
  var btnSimPlay = document.getElementById('btn-sim-play');
  var btnSimReset = document.getElementById('btn-sim-reset');
  var lifetimeSummaryCard = document.getElementById('lifetime-summary-card');
  var lifetimePointBadge = document.getElementById('lifetime-point-badge');
  var lifetimeYears = document.getElementById('lifetime-years');
  var lifetimeCycles = document.getElementById('lifetime-cycles');
  var lifetimeWear = document.getElementById('lifetime-wear');
  var lifetimeEmptyNote = document.getElementById('lifetime-empty-note');

  var exportTabBtns = Array.prototype.slice.call(document.querySelectorAll('[data-export-tab]'));
  var paneExportVideo = document.getElementById('pane-export-video');
  var paneExportReport = document.getElementById('pane-export-report');
  var selVideoDuration = document.getElementById('sel-video-duration');
  var selVideoRes = document.getElementById('sel-video-res');
  var selVideoFormat = document.getElementById('sel-video-format');
  var btnExportVideo = document.getElementById('btn-export-video');
  var btnCancelVideo = document.getElementById('btn-cancel-video');
  var videoProgressWrap = document.getElementById('video-progress-wrap');
  var videoProgressFill = document.getElementById('video-progress-fill');
  var videoProgressText = document.getElementById('video-progress-text');
  var selReportFormat = document.getElementById('sel-report-format');
  var btnExportReport = document.getElementById('btn-export-report');
  var videoNotice = document.getElementById('video-notice');

  var btnAnalyze = document.getElementById('btn-analyze');
  var btnAnalyzeLabel = document.getElementById('btn-analyze-label');
  var btnCancelAnalyze = document.getElementById('btn-cancel-analyze');
  var analyzeNotice = document.getElementById('analyze-notice');

  // Inventor-style Material Library Modal DOM
  var matlibModal = document.getElementById('material-library-modal');
  var matlibClose = document.getElementById('matlib-close');
  var matlibSearch = document.getElementById('matlib-search');
  var matlibFilterBtns = Array.prototype.slice.call(document.querySelectorAll('[data-matlib-filter]'));
  var matlibList = document.getElementById('matlib-list');
  var matlibBtnNew = document.getElementById('matlib-btn-new');
  var matlibBtnDuplicate = document.getElementById('matlib-btn-duplicate');
  var matlibBtnImport = document.getElementById('matlib-btn-import');
  var matlibBtnExport = document.getElementById('matlib-btn-export');
  var matlibDetailBadge = document.getElementById('matlib-detail-badge');
  var matlibModelBadge = document.getElementById('matlib-model-badge');
  var matlibLockBanner = document.getElementById('matlib-lock-banner');
  var matlibAiBox = document.getElementById('matlib-ai-box');
  var matlibBtnCopyPrompt = document.getElementById('matlib-btn-copy-prompt');
  var matlibAiCopyStatus = document.getElementById('matlib-ai-copy-status');
  var matlibAiPaste = document.getElementById('matlib-ai-paste');
  var matlibBtnParseAi = document.getElementById('matlib-btn-parse-ai');
  var matlibAiParseStatus = document.getElementById('matlib-ai-parse-status');
  var matFName = document.getElementById('mat-f-name');
  var matFCategory = document.getElementById('mat-f-category');
  var matFSource = document.getElementById('mat-f-source');
  var matFDesc = document.getElementById('mat-f-desc');
  var matFE = document.getElementById('mat-f-e');
  var matUE = document.getElementById('mat-u-e');
  var matCE = document.getElementById('mat-c-e');
  var matFNu = document.getElementById('mat-f-nu');
  var matFG = document.getElementById('mat-f-g');
  var matFRho = document.getElementById('mat-f-rho');
  var matURho = document.getElementById('mat-u-rho');
  var matCRho = document.getElementById('mat-c-rho');
  var matFBend = document.getElementById('mat-f-bend');
  var matUBend = document.getElementById('mat-u-bend');
  var matCBend = document.getElementById('mat-c-bend');
  var matFYield = document.getElementById('mat-f-yield');
  var matUYield = document.getElementById('mat-u-yield');
  var matCYield = document.getElementById('mat-c-yield');
  var matFUlt = document.getElementById('mat-f-ult');
  var matUUlt = document.getElementById('mat-u-ult');
  var matCUlt = document.getElementById('mat-c-ult');
  var matFCriterion = document.getElementById('mat-f-criterion');
  var matFK1 = document.getElementById('mat-f-k1');
  var matFK2 = document.getElementById('mat-f-k2');
  var matlibErrors = document.getElementById('matlib-errors');
  var matlibWarnings = document.getElementById('matlib-warnings');
  var matlibIoNotice = document.getElementById('matlib-io-notice');
  var matlibBtnDelete = document.getElementById('matlib-btn-delete');
  var matlibBtnCloseFooter = document.getElementById('matlib-btn-close-footer');
  var matlibBtnSave = document.getElementById('matlib-btn-save');
  var matlibBtnApply = document.getElementById('matlib-btn-apply');

  var CATEGORY_DEFAULTS = {
    engineered_wood: { label: 'Papan Olahan', crit: 'bending_strength', k1: 0.80, k2: 1.00, eMin: 1500, eMax: 18000, rhoMin: 350, rhoMax: 950, morMin: 12, morMax: 80 },
    solid_wood: { label: 'Kayu Utuh', crit: 'bending_strength', k1: 0.60, k2: 0.80, eMin: 5000, eMax: 22000, rhoMin: 300, rhoMax: 1150, morMin: 30, morMax: 180 },
    fibreboard: { label: 'Papan Serat / Partikel', crit: 'bending_strength', k1: 2.25, k2: 3.00, eMin: 1200, eMax: 6000, rhoMin: 500, rhoMax: 950, morMin: 8, morMax: 50 },
    steel: { label: 'Baja / Besi', crit: 'yield_strength', k1: 0.0, k2: 0.0, eMin: 170000, eMax: 230000, rhoMin: 7400, rhoMax: 8200, morMin: 150, morMax: 1500 },
    aluminium: { label: 'Aluminium', crit: 'yield_strength', k1: 0.0, k2: 0.0, eMin: 55000, eMax: 85000, rhoMin: 2400, rhoMax: 3000, morMin: 60, morMax: 600 },
    brittle_glass_stone: { label: 'Kaca / Batu Alam', crit: 'bending_strength', k1: 0.0, k2: 0.0, eMin: 20000, eMax: 110000, rhoMin: 2100, rhoMax: 3200, morMin: 5, morMax: 250 },
    polymer_acrylic: { label: 'Akrilik / Polimer', crit: 'yield_strength', k1: 1.20, k2: 1.40, eMin: 1000, eMax: 6000, rhoMin: 900, rhoMax: 1600, morMin: 20, morMax: 160 }
  };

  var GROUP_ORDER = [
    { key: 'pustaka_pribadi', label: 'Pustaka Pribadi' },
    { key: 'papan_olahan', label: 'Papan Olahan' },
    { key: 'kayu_utuh', label: 'Kayu Utuh' },
    { key: 'logam_rangka', label: 'Logam Rangka' },
    { key: 'kaca_batu_akrilik', label: 'Kaca, Batu & Akrilik' }
  ];

  var activeStep = '1';
  var lastSelectionKey = null;
  var loadedModelVersion = null;
  var loadedResultId = null;
  var hasStudioModel = false;
  var activePickMode = null;
  var manualJointFirstPart = null;
  var lastStudioError = '';
  var dismissedErrorText = null;
  var activeResultData = null;
  var activeResultStale = false;
  var resultSnapshotForceN = null;
  var resultSnapshotForceKg = null;
  var resultSnapshotMaterialName = null;
  var activeStudioName = 'Model Studio';
  var activeMaterialId = 'multipleks_20';
  var activeMaterialName = 'Multipleks Meranti / Standar';
  var activeMaterialsCatalog = [];
  var activeForceUnit = 'kg';
  var activeForceN = 196.13;
  var activeForceKg = 20.0;
  var activeTotalForceN = 196.13;
  var activeTotalForceKg = 20.0;
  var activeLoadDir = '-Z';
  var activeSupportPicks = [];
  var activeLoadPicks = [];
  var loadingMode = null;
  var analysisStartMs = 0;
  var analysisTimerId = 0;
  var analysisLastPhase = 'Menghitung kekuatan struktur...';
  var busyFailsafeId = 0;
  var matlibTemplateSig = '';
  var matlibTemplateFrag = null;
  var activeMetric = 'von_mises_mpa';
  var activeScaleMode = 'auto';
  var ghostVisible = false;
  var simMode = 'load_ramp';
  var timelineIndex = 0;
  var gpuPlaying = false;
  var videoExporting = false;
  var cancelVideoFn = null;
  var tolTimerId = 0;

  // Material Library Modal state
  var matlibFilter = 'all';
  var matlibSelectedId = 'multipleks_20';
  var matlibEditMode = 'view'; // 'view' | 'edit' | 'new'
  var matlibTargetPartId = null;

  function formatCleanNumber(val) {
    var num = Number(val);
    if (!Number.isFinite(num)) return '0';
    return Number(num.toFixed(2)).toString();
  }

  function formatCyclesText(val, rawLabel) {
    if (rawLabel) return String(rawLabel);
    var num = Number(val);
    if (!Number.isFinite(num) || num <= 0) return '—';
    return '~' + Math.round(num).toString().replace(/\B(?=(\d{3})+(?!\d))/g, '.') + '×';
  }

  function callRuby(name, arg) {
    if (window.sketchup && typeof window.sketchup[name] === 'function') {
      if (typeof arg === 'undefined') {
        window.sketchup[name]();
      } else {
        window.sketchup[name](arg);
      }
    }
  }

  function setActiveStep(stepStr) {
    var s = String(stepStr || '1');
    if (!stepPanes[s]) s = '1';
    if (activePickMode && ((s !== '2' && (activePickMode === 'support' || activePickMode === 'load')) ||
        (s !== '1' && (activePickMode === 'joint_a' || activePickMode === 'joint_b')))) {
      cancelActivePickMode();
    }
    activeStep = s;
    stepTabs.forEach(function (tab) {
      var active = tab.dataset.step === s;
      tab.classList.toggle('is-active', active);
      tab.setAttribute('aria-selected', active ? 'true' : 'false');
    });
    Object.keys(stepPanes).forEach(function (k) {
      stepPanes[k].classList.toggle('is-hidden', k !== s);
    });
    if (inspectorScroll) inspectorScroll.scrollTop = 0;
  }

  stepTabs.forEach(function (tab) {
    tab.addEventListener('click', function () {
      setActiveStep(tab.dataset.step);
    });
  });
  if (btnNextStep2) {
    btnNextStep2.addEventListener('click', function () {
      setActiveStep('2');
    });
  }

  function getTimelinePoints() {
    var lt = activeResultData && activeResultData.lifetime;
    if (!lt || !Array.isArray(lt.timeline_points)) return [];
    return lt.timeline_points;
  }

  function syncCrackHud() {
    var crackVisible = Boolean(activeResultData && viewport && viewport.isCrackVisible && viewport.isCrackVisible());
    var splitActive = Boolean(activeResultData && viewport && viewport.isFractureSplitActive && viewport.isFractureSplitActive());
    var isJointSep = Boolean(
      (viewport && viewport.getMetrics && viewport.getMetrics().fractureStyle === 'joint_separation') ||
      (activeResultData && activeResultData.fracture && (
        activeResultData.fracture.failure_cause === 'joint_failure' ||
        activeResultData.fracture.mode === 'joint_separation'
      ))
    );
    if (splitActive) {
      crackVisible = false;
    } else if (isJointSep && crackVisible) {
      hudCrackPill.textContent = '⚠ Ilustrasi sambungan lepas';
    } else {
      hudCrackPill.textContent = '⚠ Ilustrasi retak';
    }
    hudCrackPill.classList.toggle('is-hidden', !crackVisible);
  }

  function showBusyPill(text) {
    if (!viewportBusyPill || !viewportBusyText) return;
    if (busyFailsafeId) {
      window.clearTimeout(busyFailsafeId);
      busyFailsafeId = 0;
    }
    viewportBusyText.textContent = text || 'Memproses...';
    viewportBusyPill.classList.remove('is-hidden');
    busyFailsafeId = window.setTimeout(function () {
      busyFailsafeId = 0;
      if (viewportBusyPill) viewportBusyPill.classList.add('is-hidden');
    }, 15000);
  }

  function hideBusyPill() {
    if (busyFailsafeId) {
      window.clearTimeout(busyFailsafeId);
      busyFailsafeId = 0;
    }
    if (viewportBusyPill) viewportBusyPill.classList.add('is-hidden');
  }

  function setImportButtonsDisabled(disabled) {
    var flag = Boolean(disabled);
    if (btnImportSketchUp) btnImportSketchUp.disabled = flag;
    if (btnEmptyImportSu) btnEmptyImportSu.disabled = flag;
    if (btnImportStl) btnImportStl.disabled = flag;
    if (btnEmptyImportStl) btnEmptyImportStl.disabled = flag;
  }

  function showLoadingOverlay(mode, opts) {
    if (!viewportImportOverlay) return;
    opts = opts || {};
    loadingMode = mode;
    viewportEmpty.classList.add('is-hidden');
    viewportImportOverlay.classList.remove('is-hidden');
    importProgressTitle.textContent = opts.title || 'Memproses...';
    importProgressDetail.textContent = opts.detail || '';
    if (opts.indeterminate) {
      importProgressFill.classList.add('is-indeterminate');
      importProgressFill.style.width = '42%';
      importProgressPercent.textContent = opts.percentText || 'Proses';
    } else {
      importProgressFill.classList.remove('is-indeterminate');
      var pct = Math.max(0, Math.min(100, Math.round(Number(opts.percent || 0))));
      importProgressFill.style.width = pct + '%';
      importProgressPercent.textContent = pct + '%';
    }
    if (btnCancelImport) {
      btnCancelImport.classList.toggle('is-hidden', opts.cancelable === false);
    }
    if (mode === 'import') setImportButtonsDisabled(true);
  }

  function stopAnalysisElapsedTimer() {
    if (analysisTimerId) {
      window.clearInterval(analysisTimerId);
      analysisTimerId = 0;
    }
  }

  function startAnalysisElapsedTimer() {
    stopAnalysisElapsedTimer();
    analysisStartMs = Date.now();
    analysisTimerId = window.setInterval(function () {
      if (loadingMode !== 'analysis') {
        stopAnalysisElapsedTimer();
        return;
      }
      var sec = Math.max(0, Math.floor((Date.now() - analysisStartMs) / 1000));
      importProgressPercent.textContent = sec + ' dtk';
    }, 500);
  }

  function hideLoadingOverlay() {
    stopAnalysisElapsedTimer();
    loadingMode = null;
    if (viewportImportOverlay) viewportImportOverlay.classList.add('is-hidden');
    if (importProgressFill) {
      importProgressFill.classList.remove('is-indeterminate');
      importProgressFill.style.width = '0%';
    }
    setImportButtonsDisabled(false);
    if (!hasStudioModel && viewportEmpty) viewportEmpty.classList.remove('is-hidden');
  }

  function handleImportProgress(info) {
    if (!info || !info.active) {
      if (loadingMode === 'import' || loadingMode === null) hideLoadingOverlay();
      return;
    }
    stopAnalysisElapsedTimer();
    showLoadingOverlay('import', {
      percent: info.percent != null ? info.percent : 0,
      indeterminate: false,
      title: info.phase || 'Mengimpor model dari SketchUp...',
      detail: info.detail || 'Harap tunggu, jendela tetap aktif.',
      cancelable: true
    });
  }

  function handleAnalysisProgress(info) {
    if (!info || !info.active) {
      if (loadingMode === 'analysis') hideLoadingOverlay();
      return;
    }
    if (info.phase) analysisLastPhase = info.phase;
    var secText = info.elapsed_sec != null
      ? (Math.floor(Number(info.elapsed_sec)) + ' dtk')
      : (Math.max(0, Math.floor((Date.now() - (analysisStartMs || Date.now())) / 1000)) + ' dtk');
    showLoadingOverlay('analysis', {
      indeterminate: true,
      percentText: secText,
      title: analysisLastPhase || 'Menghitung kekuatan struktur...',
      detail: info.detail || 'Mesin hitung sedang memproses beban & tegangan 3D...',
      cancelable: true
    });
  }

  function renderStudioErrorBanner(errorMsg) {
    lastStudioError = errorMsg ? String(errorMsg) : '';
    if (!lastStudioError) dismissedErrorText = null;
    var shouldShow = Boolean(lastStudioError) && !activePickMode && lastStudioError !== dismissedErrorText;
    if (shouldShow) {
      viewportErrorText.textContent = lastStudioError;
      viewportErrorBanner.classList.remove('is-hidden');
    } else {
      viewportErrorText.textContent = '';
      viewportErrorBanner.classList.add('is-hidden');
    }
  }

  var uploader = window.StressTestVideoExporter
    ? window.StressTestVideoExporter.createUploader(callRuby)
    : null;

  var viewport = window.StressTestViewport3D
    ? window.StressTestViewport3D.create(canvas, {
      onJointMarkerPicked: function (jointId) {
        focusJointRow(jointId);
      },
      onRegionHover: function (pick) {
        if (activePickMode !== 'support' && activePickMode !== 'load') return;
        if (pick && pick.label) {
          viewportPickText.textContent =
            (activePickMode === 'support' ? 'Tumpuan: ' : 'Beban: ') + pick.label + ' (klik untuk pilih)';
        } else {
          viewportPickText.textContent = activePickMode === 'support'
            ? 'Klik bidang pada objek 3D untuk menandai Tumpuan'
            : 'Klik tepi atau bidang objek 3D untuk menandai titik Beban';
        }
      },
      onRegionPicked: function (mode, pick) {
        if (viewport) viewport.setPickMode(activePickMode);
        renderPickBanner();
        renderStudioErrorBanner(lastStudioError);
        showBusyPill(mode === 'load' ? 'Memasang titik beban...' : 'Memasang bidang tumpuan...');
        var payload = pick && typeof pick === 'object' ? Object.assign({}, pick) : pick;
        if (mode === 'load' && payload && typeof payload === 'object') {
          payload.load_direction = (selLoadDirection && selLoadDirection.value) || activeLoadDir || '-Z';
          if (Number.isFinite(activeForceN) && activeForceN > 0) {
            payload.force_n = activeForceN;
          }
        }
        callRuby('select_studio_region', JSON.stringify({ mode: mode, pick: payload }));
      },
      onPartHover: function (part) {
        if (activePickMode !== 'joint_a' && activePickMode !== 'joint_b') return;
        if (part && part.name) {
          viewportPickText.textContent = activePickMode === 'joint_a'
            ? 'Bagian 1: ' + part.name + ' (klik untuk pilih)'
            : 'Bagian 2: ' + part.name + ' (klik untuk sambung)';
        } else {
          renderPickBanner();
        }
      },
      onPartPicked: function (mode, part) {
        if (mode === 'joint_a') {
          manualJointFirstPart = part;
          activePickMode = 'joint_b';
          viewport.setPickMode('joint_b', part);
          renderPickBanner();
          return;
        }
        if (mode === 'joint_b') {
          if (manualJointFirstPart && String(part.part_id) === String(manualJointFirstPart.part_id)) {
            viewportPickText.textContent = 'Pilih bagian yang berbeda dari "' + (manualJointFirstPart.name || 'Bagian 1') + '"';
            return;
          }
          var partAId = manualJointFirstPart ? manualJointFirstPart.part_id : null;
          manualJointFirstPart = null;
          activePickMode = null;
          viewport.setPickMode(null);
          btnManualJoint.classList.remove('is-active');
          renderPickBanner();
          renderStudioErrorBanner(lastStudioError);
          if (partAId != null && part && part.part_id != null) {
            showBusyPill('Menyambungkan bagian...');
            callRuby('add_manual_joint', JSON.stringify({ part_a_id: partAId, part_b_id: part.part_id }));
          }
        }
      },
      onPlaybackFrame: function (factor) {
        updatePlayFactorDom(factor, true);
      },
      onTimelineFrame: function (idx) {
        applyTimelinePoint(idx, true);
      }
    })
    : null;

  function applyTheme(mode) {
    var isDark = mode === 'dark';
    if (isDark) ROOT_DOC.setAttribute('data-theme', 'dark');
    else ROOT_DOC.removeAttribute('data-theme');
    toggle.setAttribute('aria-checked', isDark ? 'true' : 'false');
    if (viewport) viewport.setTheme(isDark);
    try {
      window.localStorage.setItem(THEME_KEY, isDark ? 'dark' : 'light');
    } catch (err) {
      // Ignore storage errors.
    }
  }

  try {
    var savedTheme = window.localStorage.getItem(THEME_KEY);
    if (savedTheme === 'dark' || (!savedTheme && window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches)) {
      applyTheme('dark');
    }
  } catch (err) {
    if (window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches) {
      applyTheme('dark');
    }
  }

  toggle.addEventListener('click', function () {
    applyTheme(ROOT_DOC.getAttribute('data-theme') === 'dark' ? 'light' : 'dark');
  });

  btnDismissError.addEventListener('click', function () {
    dismissedErrorText = lastStudioError || viewportErrorText.textContent || '__dismissed__';
    viewportErrorBanner.classList.add('is-hidden');
    viewportErrorText.textContent = '';
    callRuby('dismiss_studio_error');
  });

  exportTabBtns.forEach(function (tabBtn) {
    tabBtn.addEventListener('click', function () {
      var tab = tabBtn.dataset.exportTab;
      exportTabBtns.forEach(function (b) {
        var active = b === tabBtn;
        b.classList.toggle('is-active', active);
        b.setAttribute('aria-selected', active ? 'true' : 'false');
      });
      paneExportVideo.classList.toggle('is-hidden', tab !== 'video');
      paneExportReport.classList.toggle('is-hidden', tab !== 'report');
    });
  });

  function cancelActivePickMode() {
    activePickMode = null;
    manualJointFirstPart = null;
    btnManualJoint.classList.remove('is-active');
    if (viewport) viewport.setPickMode(null);
    renderPickBanner();
    renderStudioErrorBanner(lastStudioError);
    callRuby('set_studio_pick_mode', '');
  }

  function armPickMode(mode) {
    if (!hasStudioModel) {
      callRuby(mode === 'support' ? 'start_pick_support' : 'start_pick_load');
      return;
    }
    manualJointFirstPart = null;
    btnManualJoint.classList.remove('is-active');
    activePickMode = activePickMode === mode ? null : mode;
    if (viewport) viewport.setPickMode(activePickMode);
    renderPickBanner();
    renderStudioErrorBanner(lastStudioError);
    callRuby('set_studio_pick_mode', activePickMode || '');
    btnPickSupport.classList.toggle('is-active', activePickMode === 'support');
    btnPickLoad.classList.toggle('is-active', activePickMode === 'load');
  }

  function renderPickBanner() {
    if (!activePickMode) {
      viewportPickBanner.classList.add('is-hidden');
      return;
    }
    viewportPickBanner.classList.remove('is-hidden');
    if (activePickMode === 'joint_a') {
      viewportPickText.textContent = 'Klik bagian pertama di layar 3D untuk disambung';
    } else if (activePickMode === 'joint_b') {
      var firstName = (manualJointFirstPart && manualJointFirstPart.name) || 'Bagian 1';
      viewportPickText.textContent = 'Bagian 1: ' + firstName + ' — Klik bagian ke-2 untuk disambung';
    } else if (activePickMode === 'support') {
      viewportPickText.textContent = 'Klik bidang tumpuan di 3D (bebas pilih banyak; seret untuk putar, klik ulang untuk batal)';
    } else {
      viewportPickText.textContent = 'Klik tepi/bidang beban di 3D (bebas pilih banyak; seret untuk putar, klik ulang untuk batal)';
    }
  }

  if (btnCancelImport) {
    btnCancelImport.addEventListener('click', function () {
      var curMode = loadingMode;
      hideLoadingOverlay();
      if (curMode === 'analysis') {
        callRuby('cancel_analysis');
      } else {
        callRuby('cancel_import');
      }
    });
  }

  btnImportSketchUp.addEventListener('click', function () {
    showLoadingOverlay('import', {
      percent: 2,
      title: 'Menghubungi SketchUp...',
      detail: 'Memeriksa komponen terpilih...',
      cancelable: true
    });
    callRuby('import_from_sketchup');
  });
  btnEmptyImportSu.addEventListener('click', function () {
    showLoadingOverlay('import', {
      percent: 2,
      title: 'Menghubungi SketchUp...',
      detail: 'Memeriksa komponen terpilih...',
      cancelable: true
    });
    callRuby('import_from_sketchup');
  });
  btnImportStl.addEventListener('click', function () { callRuby('import_stl_file'); });
  btnEmptyImportStl.addEventListener('click', function () { callRuby('import_stl_file'); });

  camButtons.forEach(function (btn) {
    btn.addEventListener('click', function () {
      var preset = btn.dataset.cam;
      if (viewport) viewport.setCameraPreset(preset);
      camButtons.forEach(function (other) {
        if (other.dataset.cam !== 'reset') other.classList.toggle('is-active', other === btn);
      });
    });
  });

  btnPickCancel.addEventListener('click', cancelActivePickMode);
  document.addEventListener('keydown', function (ev) {
    if (ev.key === 'Escape' && activePickMode) cancelActivePickMode();
  });
  document.getElementById('btn-refresh-icon').addEventListener('click', function () { callRuby('refresh'); });

  function submitPartName() { callRuby('rename_selected', inpPartName.value); }
  btnSaveName.addEventListener('click', submitPartName);
  inpPartName.addEventListener('keydown', function (event) {
    if (event.key === 'Enter') { event.preventDefault(); submitPartName(); }
  });
  btnScopeAll.addEventListener('click', function () { callRuby('set_rename_scope', 'all_same_size'); });
  btnScopeSelected.addEventListener('click', function () { callRuby('set_rename_scope', 'selected_only'); });
  btnSelectAll.addEventListener('click', function () { callRuby('select_all_parts'); });
  btnClearSelect.addEventListener('click', function () { callRuby('clear_part_selection'); });
  partsDrawer.addEventListener('toggle', function () { if (partsDrawer.open) scrollToSelectedPart(); });
  btnOrganizeDupes.addEventListener('click', function () { callRuby('organize_duplicates'); });
  btnAutoNameAll.addEventListener('click', function () { callRuby('auto_name_all'); });

  selMaterial.addEventListener('change', function () { callRuby('set_material', selMaterial.value); });
  if (selGrainDirection) {
    selGrainDirection.addEventListener('change', function () {
      callRuby('set_grain_direction', selGrainDirection.value);
    });
  }

  function updateForceDisplayHelper() {
    var raw = Number(String(inpForce.value || '').replace(',', '.'));
    if (!Number.isFinite(raw) || raw <= 0) {
      forceEquivNote.textContent = 'Isi angka lebih dari 0';
      presetChipBtns.forEach(function (b) { b.classList.remove('is-active'); });
      return;
    }
    if (activeForceUnit === 'kg') {
      activeForceKg = raw;
      activeForceN = raw * GRAVITY;
      forceEquivNote.textContent = 'Setara ' + formatCleanNumber(activeForceN) + ' N';
    } else {
      activeForceN = raw;
      activeForceKg = raw / GRAVITY;
      forceEquivNote.textContent = 'Setara ' + formatCleanNumber(activeForceKg) + ' kg';
    }
    updateLoadTotalSummary();
    presetChipBtns.forEach(function (b) {
      var targetKg = Number(b.dataset.forceKg || 0);
      b.classList.toggle('is-active', activeForceUnit === 'kg' && Math.abs(raw - targetKg) < 0.1);
    });
  }

  inpForce.addEventListener('input', function () {
    updateForceDisplayHelper();
    callRuby('set_force', inpForce.value);
  });

  btnUnitKg.addEventListener('click', function () {
    if (activeForceUnit === 'kg') return;
    activeForceUnit = 'kg';
    btnUnitKg.classList.add('is-active');
    btnUnitN.classList.remove('is-active');
    lblForceLabel.textContent = activeLoadPicks.length >= 1 ? 'Berat Beban Baru' : 'Berat Beban';
    forceUnitBadge.textContent = 'kg';
    inpForce.value = formatCleanNumber(activeForceKg);
    updateForceDisplayHelper();
    renderPickChips(loadPicksList, activeLoadPicks, 'remove_load_pick', 'beban', { allowPerPickDirection: true, allowPerPickForce: true });
    updateLoadTotalSummary();
    callRuby('set_force_unit', 'kg');
  });

  btnUnitN.addEventListener('click', function () {
    if (activeForceUnit === 'n') return;
    activeForceUnit = 'n';
    btnUnitN.classList.add('is-active');
    btnUnitKg.classList.remove('is-active');
    lblForceLabel.textContent = activeLoadPicks.length >= 1 ? 'Gaya Beban Baru' : 'Gaya Beban';
    forceUnitBadge.textContent = 'N';
    inpForce.value = formatCleanNumber(activeForceN);
    updateForceDisplayHelper();
    renderPickChips(loadPicksList, activeLoadPicks, 'remove_load_pick', 'beban', { allowPerPickDirection: true, allowPerPickForce: true });
    updateLoadTotalSummary();
    callRuby('set_force_unit', 'n');
  });

  presetChipBtns.forEach(function (btn) {
    btn.addEventListener('click', function () {
      var kg = Number(btn.dataset.forceKg || 80);
      activeForceUnit = 'kg';
      btnUnitKg.classList.add('is-active');
      btnUnitN.classList.remove('is-active');
      lblForceLabel.textContent = activeLoadPicks.length >= 1 ? 'Berat Beban Baru' : 'Berat Beban';
      forceUnitBadge.textContent = 'kg';
      inpForce.value = String(kg);
      updateForceDisplayHelper();
      callRuby('set_force_unit', 'kg');
      callRuby('set_force', String(kg));
    });
  });

  if (btnApplyAllLoadForce) {
    btnApplyAllLoadForce.addEventListener('click', function () {
      showBusyPill('Menyamakan berat beban...');
      callRuby('apply_force_to_all_load_picks', inpForce.value);
    });
  }

  selLoadDirection.addEventListener('change', function () {
    activeLoadDir = selLoadDirection.value || '-Z';
    if (viewport) viewport.setLoadDirection(activeLoadDir);
    callRuby('set_load_direction', activeLoadDir);
  });

  inpJointTolerance.addEventListener('input', function () {
    jointToleranceVal.textContent = formatCleanNumber(inpJointTolerance.value) + ' mm';
    if (tolTimerId) window.clearTimeout(tolTimerId);
    tolTimerId = window.setTimeout(function () {
      tolTimerId = 0;
      showBusyPill('Menghitung ulang sambungan...');
      callRuby('set_joint_tolerance', String(inpJointTolerance.value));
    }, 140);
  });
  inpJointTolerance.addEventListener('change', function () {
    if (tolTimerId) { window.clearTimeout(tolTimerId); tolTimerId = 0; }
    jointToleranceVal.textContent = formatCleanNumber(inpJointTolerance.value) + ' mm';
    showBusyPill('Menghitung ulang sambungan...');
    callRuby('set_joint_tolerance', String(inpJointTolerance.value));
  });

  if (btnApplyAllMaterials && selAllPartMaterials) {
    btnApplyAllMaterials.addEventListener('click', function () {
      if (!selAllPartMaterials.value) return;
      showBusyPill('Menerapkan bahan ke semua bagian...');
      callRuby('set_all_parts_material', selAllPartMaterials.value);
    });
  }

  if (btnApplyAllJoints && selAllJointModes) {
    btnApplyAllJoints.addEventListener('click', function () {
      if (!selAllJointModes.value) return;
      showBusyPill('Menerapkan mode ke semua sambungan...');
      callRuby('set_all_joints_mode', selAllJointModes.value);
    });
  }

  btnManualJoint.addEventListener('click', function () {
    if (!hasStudioModel) return;
    if (activePickMode === 'joint_a' || activePickMode === 'joint_b') {
      cancelActivePickMode();
      return;
    }
    manualJointFirstPart = null;
    activePickMode = 'joint_a';
    btnManualJoint.classList.add('is-active');
    if (viewport) viewport.setPickMode('joint_a');
    renderPickBanner();
    renderStudioErrorBanner(lastStudioError);
    callRuby('set_studio_pick_mode', 'joint_a');
  });

  btnInstallSolver.addEventListener('click', function () { callRuby('install_solver'); });
  btnPickSupport.addEventListener('click', function () { armPickMode('support'); });
  btnPickLoad.addEventListener('click', function () { armPickMode('load'); });
  btnPickSupportSu.addEventListener('click', function () { callRuby('start_pick_support'); });
  btnPickLoadSu.addEventListener('click', function () { callRuby('start_pick_load'); });
  btnClearPicks.addEventListener('click', function () {
    cancelActivePickMode();
    callRuby('clear_picks');
  });

  btnAnalyze.addEventListener('click', function () {
    if (activePickMode) cancelActivePickMode();
    analysisLastPhase = 'Menyiapkan data simulasi...';
    showLoadingOverlay('analysis', {
      indeterminate: true,
      percentText: '0 dtk',
      title: 'Menyiapkan data simulasi...',
      detail: 'Mengirim model & beban ke mesin hitung FEM...',
      cancelable: true
    });
    startAnalysisElapsedTimer();
    callRuby('run_analysis');
  });
  btnCancelAnalyze.addEventListener('click', function () {
    hideLoadingOverlay();
    callRuby('cancel_analysis');
  });

  chkOverlayVisible.addEventListener('change', function () {
    callRuby('set_overlay_visible', chkOverlayVisible.checked ? 'true' : 'false');
  });
  btnClearOverlay.addEventListener('click', function () {
    gpuPlaying = false;
    loadedResultId = null;
    if (viewport) {
      viewport.setPlaying(false);
      viewport.setSurfaceMesh(null, null);
    }
    callRuby('clear_overlay');
  });

  btnToggleGhost.addEventListener('click', function () {
    ghostVisible = !ghostVisible;
    btnToggleGhost.classList.toggle('is-active', ghostVisible);
    btnToggleGhost.setAttribute('aria-pressed', ghostVisible ? 'true' : 'false');
    if (viewport) viewport.setGhostVisible(ghostVisible);
  });

  metricButtons.forEach(function (btn) {
    btn.addEventListener('click', function () {
      activeMetric = btn.dataset.metric;
      if (viewport) viewport.setVisualization(activeMetric, activeScaleMode);
      callRuby('set_overlay_metric', activeMetric);
    });
  });

  scaleButtons.forEach(function (btn) {
    btn.addEventListener('click', function () {
      activeScaleMode = btn.dataset.scale;
      if (viewport) viewport.setVisualization(activeMetric, activeScaleMode);
      callRuby('set_overlay_scale_mode', activeScaleMode);
      if (activeResultData && simMode === 'load_ramp') {
        updatePlayFactorDom(viewport ? viewport.getLoadFactor() : 1.0, gpuPlaying);
      }
    });
  });

  function updatePlayButtonVisual(playing) {
    gpuPlaying = Boolean(playing);
    btnSimPlay.classList.toggle('is-playing', gpuPlaying);
    btnSimPlay.setAttribute('aria-label', gpuPlaying ? 'Jeda animasi' : 'Putar animasi');
    btnSimPlay.innerHTML = gpuPlaying
      ? '<svg width="12" height="12" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><rect x="6" y="4" width="4" height="16" rx="1"/><rect x="14" y="4" width="4" height="16" rx="1"/></svg>'
      : '<svg width="12" height="12" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><polygon points="6,4 20,12 6,20"/></svg>';
  }

  function updatePlayFactorDom(factor, playing) {
    var clamped = Math.max(0.0, Math.min(1.0, Number(factor)));
    var pct = Math.round(clamped * 100);
    if (simMode === 'load_ramp') {
      if (document.activeElement !== simSlider) simSlider.value = String(pct);
      simPercent.textContent = pct + '%';
      if (activeResultData && activeResultData.summary) {
        var s = activeResultData.summary;
        var baseSf = Number(s.min_safety_factor || 0);
        var effSf = clamped > 0.005 ? (baseSf / clamped) : 999.0;
        var crackVis = Boolean(viewport && viewport.isCrackVisible && viewport.isCrackVisible());
        var isAman = effSf >= 1.0 && !crackVis;
        hudStatusPill.classList.remove('is-hidden');
        hudStatusPill.className = 'hud-pill ' + (isAman ? 'is-aman' : 'is-kritis');
        var sfTxt = effSf >= 99 ? '>99×' : (effSf.toFixed(2) + '×');
        hudStatusPill.textContent = (isAman ? '✓ AMAN' : '⚠ TIDAK KUAT') + ' · SF ' + sfTxt;

        var dCur = (Number(s.max_displacement_mm || 0) * clamped).toFixed(2);
        var baseKg = (resultSnapshotForceKg != null && resultSnapshotForceKg > 0) ? resultSnapshotForceKg : activeTotalForceKg;
        var curKg = formatCleanNumber(baseKg * clamped);
        var metricsText = curKg + ' kg · Lentur ' + dCur + ' mm (' + pct + '%)';
        var recScale = (viewport && viewport.getMetrics) ? Number(viewport.getMetrics().recommendedScale || 1.0) : 1.0;
        if (activeScaleMode === 'auto' && viewport && viewport.getMetrics && recScale > 1.25 && Number(s.max_displacement_mm || 0) > 0) {
          metricsText += ' · Visual ×' + formatCleanNumber(recScale);
        }
        hudMetricsPill.classList.remove('is-hidden');
        hudMetricsPill.textContent = metricsText;
      }
    }
    updatePlayButtonVisual(playing);
    syncCrackHud();
  }

  function applyTimelinePoint(idx, playing) {
    var points = getTimelinePoints();
    if (!points.length) return;
    var safeIdx = Math.max(0, Math.min(points.length - 1, Math.round(Number(idx || 0))));
    timelineIndex = safeIdx;
    var pt = points[safeIdx];
    if (document.activeElement !== simSlider) simSlider.value = String(safeIdx);
    var labelText = pt.label || ('Titik ' + (safeIdx + 1));
    simPercent.textContent = labelText;
    lifetimePointBadge.textContent = labelText;

    var wearPct = pt.damage_percent != null
      ? Number(pt.damage_percent)
      : (pt.degradation_percent != null
        ? Number(pt.degradation_percent)
        : (pt.wear_percent != null ? Number(pt.wear_percent) : Math.max(0, (1 - Number(pt.strength_factor != null ? pt.strength_factor : 1)) * 100)));
    lifetimeWear.textContent = Math.round(wearPct) + '%';

    if (viewport) viewport.setTimeState(pt);

    if (activeResultData && activeResultData.summary) {
      var s = activeResultData.summary;
      var loadRatio = pt.load_factor != null ? Number(pt.load_factor) : 1.0;
      var creep = pt.creep_multiplier != null ? Number(pt.creep_multiplier) : 1.0;
      var sfFactor = pt.strength_factor != null ? Number(pt.strength_factor) : 1.0;
      var dCur = pt.estimated_disp_mm != null
        ? Number(pt.estimated_disp_mm).toFixed(2)
        : (Number(s.max_displacement_mm || 0) * loadRatio * creep).toFixed(2);
      var effSf = pt.effective_safety_factor != null
        ? Number(pt.effective_safety_factor)
        : (Number(s.min_safety_factor || 0) * sfFactor);
      var isAman = s.status_aman === 'AMAN' && effSf >= 1.0 && !pt.crack_active;
      hudStatusPill.className = 'hud-pill ' + (isAman ? 'is-aman' : 'is-kritis');
      hudStatusPill.textContent = (isAman ? '✓ AMAN' : '⚠ TIDAK KUAT') + ' · SF ' + effSf.toFixed(2) + '×';
      hudMetricsPill.classList.remove('is-hidden');
      hudMetricsPill.textContent = 'Lentur ' + dCur + ' mm (' + labelText + ')';
    }
    updatePlayButtonVisual(playing);
    syncCrackHud();
  }

  function renderLifetimeSummaryCard() {
    var lt = activeResultData && activeResultData.lifetime;
    var points = getTimelinePoints();
    if (simMode !== 'timeline') {
      lifetimeControls.classList.add('is-hidden');
      lifetimeSummaryCard.classList.add('is-hidden');
      return;
    }
    lifetimeControls.classList.remove('is-hidden');
    lifetimeSummaryCard.classList.remove('is-hidden');

    if (!lt || !points.length) {
      lifetimeYears.textContent = '—';
      lifetimeCycles.textContent = '—';
      lifetimeWear.textContent = '0%';
      lifetimePointBadge.textContent = '—';
      lifetimeEmptyNote.classList.remove('is-hidden');
      return;
    }

    lifetimeEmptyNote.classList.add('is-hidden');
    var yearsMin = lt.estimated_safe_years_min != null ? lt.estimated_safe_years_min : lt.safe_years_min;
    var yearsMax = lt.estimated_safe_years_max != null ? lt.estimated_safe_years_max : lt.safe_years_max;
    var yearsText = lt.safe_years_label || lt.estimated_years_range;
    if (!yearsText && yearsMin != null && yearsMax != null) {
      yearsText = Number(yearsMin) >= 50
        ? ('>' + formatCleanNumber(yearsMin) + ' tahun')
        : (formatCleanNumber(yearsMin) + '–' + formatCleanNumber(yearsMax) + ' tahun');
    }
    lifetimeYears.textContent = yearsText || '—';
    var cyclesRaw = lt.estimated_safe_cycles != null ? lt.estimated_safe_cycles : lt.estimated_cycles;
    lifetimeCycles.textContent = formatCyclesText(cyclesRaw, lt.estimated_cycles_label);
    if (lt.summary_text) lifetimeSummaryCard.title = lt.summary_text;
  }

  function setSimMode(nextMode) {
    simMode = nextMode === 'timeline' ? 'timeline' : 'load_ramp';
    btnModeLoadRamp.classList.toggle('is-active', simMode === 'load_ramp');
    btnModeTimeline.classList.toggle('is-active', simMode === 'timeline');
    if (viewport) {
      viewport.setPlaying(false);
      viewport.setSimMode(simMode);
    }
    updatePlayButtonVisual(false);

    if (simMode === 'timeline') {
      var points = getTimelinePoints();
      if (viewport) viewport.setTimelinePoints(points);
      renderLifetimeSummaryCard();
      if (points.length > 0) {
        simSlider.min = '0';
        simSlider.max = String(points.length - 1);
        if (timelineIndex >= points.length) timelineIndex = 0;
        simSlider.value = String(timelineIndex);
        applyTimelinePoint(timelineIndex, false);
      } else {
        simSlider.min = '0';
        simSlider.max = '0';
        simSlider.value = '0';
        simPercent.textContent = '—';
      }
    } else {
      renderLifetimeSummaryCard();
      simSlider.min = '0';
      simSlider.max = '100';
      if (viewport) viewport.setTimeState(null);
      updatePlayFactorDom(viewport ? viewport.getLoadFactor() : 1.0, false);
    }
    syncCrackHud();
  }

  btnModeLoadRamp.addEventListener('click', function () { setSimMode('load_ramp'); });
  btnModeTimeline.addEventListener('click', function () { setSimMode('timeline'); });

  function emitLifetimeOptions() {
    callRuby('set_lifetime_options', JSON.stringify({
      usage_mode: selLifetimeUsage.value,
      cycles_per_day: Number(selLifetimeIntensity.value || 25),
      environment: selLifetimeEnv.value
    }));
  }
  selLifetimeUsage.addEventListener('change', emitLifetimeOptions);
  selLifetimeIntensity.addEventListener('change', emitLifetimeOptions);
  selLifetimeEnv.addEventListener('change', emitLifetimeOptions);

  simSlider.addEventListener('input', function () {
    if (simMode === 'timeline') {
      if (viewport) viewport.setPlaying(false);
      applyTimelinePoint(Number(simSlider.value || 0), false);
      return;
    }
    var factor = Number(simSlider.value || 0) / 100.0;
    if (viewport) {
      viewport.setPlaying(false);
      viewport.setLoadFactor(factor);
    }
    updatePlayFactorDom(factor, false);
    if (chkOverlayVisible.checked) callRuby('set_sim_load_factor', String(factor));
  });

  btnSimPlay.addEventListener('click', function () {
    var nextPlay = !gpuPlaying;
    if (viewport) viewport.setPlaying(nextPlay);
    if (simMode === 'timeline') {
      updatePlayButtonVisual(nextPlay);
      return;
    }
    updatePlayFactorDom(viewport ? viewport.getLoadFactor() : 1.0, nextPlay);
    if (chkOverlayVisible.checked) callRuby('toggle_sim_play', nextPlay ? 'true' : 'false');
  });

  btnSimReset.addEventListener('click', function () {
    if (viewport) viewport.setPlaying(false);
    if (simMode === 'timeline') {
      applyTimelinePoint(0, false);
      return;
    }
    if (viewport) viewport.setLoadFactor(1.0);
    updatePlayFactorDom(1.0, false);
    if (chkOverlayVisible.checked) callRuby('reset_sim');
  });

  function setVideoUiState(busy, pct, text, noticeKind, noticeMsg) {
    videoExporting = busy;
    btnExportVideo.disabled = busy || !activeResultData;
    btnExportReport.disabled = busy || !activeResultData;
    btnCancelVideo.classList.toggle('is-hidden', !busy);
    videoProgressWrap.classList.toggle('is-hidden', !busy);
    if (busy) {
      videoProgressFill.style.width = Math.round(Math.max(0, Math.min(1, pct || 0)) * 100) + '%';
      videoProgressText.textContent = text || 'Menyiapkan video...';
    }
    if (noticeMsg) {
      videoNotice.className = 'notice-box ' + (noticeKind || '');
      videoNotice.textContent = noticeMsg;
    } else if (busy) {
      videoNotice.className = 'notice-box is-hidden';
      videoNotice.textContent = '';
    }
  }

  function startVideoExport(overrideOpts) {
    overrideOpts = overrideOpts || {};
    if (videoExporting || !activeResultData || !viewport || !window.StressTestVideoExporter) {
      return Promise.resolve(null);
    }
    if (activeResultStale) {
      if (videoNotice) {
        videoNotice.className = 'notice-box is-warn';
        videoNotice.textContent = 'Pengaturan telah diubah. Hitung ulang analisis sebelum ekspor video.';
      }
      return Promise.resolve(null);
    }
    var durationSec = overrideOpts.durationSec != null ? Number(overrideOpts.durationSec) : Number(selVideoDuration.value || 6);
    var resVal = overrideOpts.res || selVideoRes.value || '1080p';
    var width = resVal === '1080p' ? 1920 : 1280;
    var height = resVal === '1080p' ? 1080 : 720;
    var preferredExt = overrideOpts.format || selVideoFormat.value || 'mp4';

    var s = activeResultData.summary || {};
    var mRange = ((activeResultData.legend || {}).metrics || {})[activeMetric] || {};
    var timelinePts = getTimelinePoints();
    var loadDirs = activeLoadPicks.map(function (p) {
      return (p && (p.load_direction || p.direction)) ? String(p.load_direction || p.direction) : activeLoadDir;
    }).filter(function (v, idx, arr) { return v && arr.indexOf(v) === idx; });
    var dirSummary = loadDirs.length > 0 ? loadDirs.join(' / ') : activeLoadDir;
    var expForceN = (resultSnapshotForceN != null && resultSnapshotForceN > 0) ? resultSnapshotForceN : activeTotalForceN;
    var expForceKg = (resultSnapshotForceKg != null && resultSnapshotForceKg > 0) ? resultSnapshotForceKg : activeTotalForceKg;
    var partsSum = Array.isArray(activeResultData.parts_summary) ? activeResultData.parts_summary : [];
    var expMatName = resultSnapshotMaterialName || activeMaterialName;
    if (partsSum.length > 1) {
      var weakest = partsSum.slice().sort(function (a, b) {
        return Number(a.min_safety_factor || 9999) - Number(b.min_safety_factor || 9999);
      })[0];
      if (weakest && weakest.material_name) {
        expMatName = 'Multi-Material (' + weakest.material_name + ')';
      }
    }
    var meta = {
      dark: ROOT_DOC.getAttribute('data-theme') === 'dark',
      partName: activeStudioName,
      subline: expMatName + ' · Beban ' + formatCleanNumber(expForceKg) + ' kg (' + formatCleanNumber(expForceN) + ' N · ' + dirSummary + ')',
      statusAman: s.status_aman || 'AMAN',
      safetyFactor: s.min_safety_factor || 0,
      maxVm: s.max_von_mises_mpa || 0,
      maxDisp: s.max_displacement_mm || 0,
      legendTitle: (mRange.title || 'Tekanan Von Mises') + (mRange.unit ? ' (' + mRange.unit + ')' : ''),
      legendMin: formatCleanNumber(mRange.min != null ? mRange.min : 0),
      legendMax: formatCleanNumber(mRange.max != null ? mRange.max : 0),
      invert: activeMetric === 'safety_factor',
      simMode: simMode,
      timelinePoints: timelinePts,
      activeTimelinePoint: simMode === 'timeline' ? (timelinePts[timelineIndex] || null) : null,
      safeYearsLabel: lifetimeYears.textContent || '—'
    };

    var slug = activeStudioName.toLowerCase().replace(/[^a-z0-9]+/g, '_').replace(/^_|_$/g, '') || 'simulasi';
    setVideoUiState(true, 0.02, 'Menyiapkan ekspor video ' + (width >= 1920 ? '1080p FHD' : '720p HD') + '...', '', '');

    return window.StressTestVideoExporter.exportFrameSequence({
      viewport: viewport,
      canvas: canvas,
      uploader: uploader,
      suggestedName: 'stresstest_' + slug + '.' + preferredExt,
      durationSec: durationSec,
      fps: 30,
      width: width,
      height: height,
      preferredExt: preferredExt,
      meta: meta,
      onProgress: function (p, msg) { setVideoUiState(true, p, msg || '', '', ''); },
      onCancelRef: function (fn) { cancelVideoFn = fn; }
    }).then(function (out) {
      cancelVideoFn = null;
      var done = out && out.result;
      if (done && done.cancelled) {
        setVideoUiState(false, 0, '', '', 'Ekspor video dibatalkan.');
        return out;
      }
      var msg = (done && done.message) || 'Video berhasil disimpan.';
      var kind = (done && done.ok === false) ? 'is-err' : 'is-ok';
      setVideoUiState(false, 0, '', kind, msg);
      return out;
    }).catch(function (err) {
      cancelVideoFn = null;
      var cancelled = err && String(err.message || '').indexOf('dibatalkan') >= 0;
      setVideoUiState(false, 0, '', cancelled ? '' : 'is-warn', (err && err.message) || 'Ekspor video gagal.');
      return { error: err ? err.message : 'failed' };
    });
  }

  function startReportExport(overrideFormat) {
    if (!activeResultData) return;
    if (activeResultStale) {
      if (videoNotice) {
        videoNotice.className = 'notice-box is-warn';
        videoNotice.textContent = 'Pengaturan telah diubah. Hitung ulang analisis sebelum menyimpan laporan.';
      }
      return;
    }
    var fmt = overrideFormat || selReportFormat.value || 'pdf';
    var mRange = ((activeResultData.legend || {}).metrics || {})[activeMetric] || {};
    var timelinePts = getTimelinePoints();
    var activePt = simMode === 'timeline' ? timelinePts[timelineIndex] : null;
    var imgB64 = '';
    if (fmt !== 'csv' && window.StressTestReportExporter && viewport) {
      var prevFactor = viewport.getLoadFactor ? viewport.getLoadFactor() : 1.0;
      imgB64 = window.StressTestReportExporter.captureJpegSnapshot({
        canvas: canvas,
        viewport: viewport,
        legendTitle: (mRange.title || 'Tekanan Von Mises') + (mRange.unit ? ' (' + mRange.unit + ')' : ''),
        legendMin: formatCleanNumber(mRange.min != null ? mRange.min : 0),
        legendMax: formatCleanNumber(mRange.max != null ? mRange.max : 0),
        invert: activeMetric === 'safety_factor',
        showCrackHud: Boolean(viewport.isCrackVisible && viewport.isCrackVisible()),
        showSplitHud: Boolean(viewport.isFractureSplitActive && viewport.isFractureSplitActive()),
        timelineSummaryLabel: activePt ? ('Estimasi umur pakai: ' + (lifetimeYears.textContent || '—') + ' · ' + (activePt.label || '')) : '',
        syncViewport: function () {
          if (viewport.setSimMode) viewport.setSimMode(simMode);
          if (simMode === 'timeline' && activePt && viewport.setTimeState) viewport.setTimeState(activePt);
          else if (viewport.setLoadFactor) viewport.setLoadFactor(1.0);
          viewport.setGhostVisible(ghostVisible);
        }
      });
      if (simMode !== 'timeline' && viewport.setLoadFactor && prevFactor < 0.999) {
        viewport.setLoadFactor(prevFactor);
        updatePlayFactorDom(prevFactor, gpuPlaying);
      }
    }
    videoNotice.className = 'notice-box';
    videoNotice.textContent = 'Menyusun laporan ' + fmt.toUpperCase() + '...';
    showBusyPill('Menyusun laporan ' + fmt.toUpperCase() + '...');
    callRuby('export_report', JSON.stringify({
      format: fmt,
      part_name: activeStudioName,
      image_jpeg_b64: imgB64
    }));
  }

  btnExportVideo.addEventListener('click', function () { startVideoExport(); });
  btnCancelVideo.addEventListener('click', function () { if (cancelVideoFn) cancelVideoFn(); });
  btnExportReport.addEventListener('click', function () { startReportExport(); });

  function buildMaterialTemplateFragment(items, sig) {
    if (matlibTemplateSig === sig && matlibTemplateFrag) return matlibTemplateFrag;
    var frag = document.createDocumentFragment();
    var grouped = {};
    items.forEach(function (item) {
      var gk = item.group_key || (item.builtin === false ? 'pustaka_pribadi' : 'papan_olahan');
      if (!grouped[gk]) grouped[gk] = [];
      grouped[gk].push(item);
    });

    var renderedKeys = {};
    GROUP_ORDER.forEach(function (gMeta) {
      var list = grouped[gMeta.key];
      if (!list || !list.length) return;
      renderedKeys[gMeta.key] = true;
      var og = document.createElement('optgroup');
      og.label = gMeta.label;
      list.forEach(function (item) {
        var opt = document.createElement('option');
        opt.value = item.id;
        opt.textContent = item.builtin === false ? ('★ ' + item.name) : item.name;
        og.appendChild(opt);
      });
      frag.appendChild(og);
    });

    Object.keys(grouped).forEach(function (gk) {
      if (renderedKeys[gk]) return;
      grouped[gk].forEach(function (item) {
        var opt = document.createElement('option');
        opt.value = item.id;
        opt.textContent = item.name;
        frag.appendChild(opt);
      });
    });
    matlibTemplateSig = sig;
    matlibTemplateFrag = frag;
    return frag;
  }

  function populateMaterialsGrouped(selectEl, items, currentId) {
    if (!Array.isArray(items) || items.length === 0) return;
    var sig = items.map(function (item) { return item.id + ':' + item.name + ':' + (item.group_key || ''); }).join('|');
    if (selectEl.dataset.sig !== sig) {
      selectEl.innerHTML = '';
      selectEl.appendChild(buildMaterialTemplateFragment(items, sig).cloneNode(true));
      selectEl.dataset.sig = sig;
    }
    if (currentId && selectEl.value !== currentId) selectEl.value = currentId;
  }

  function pickForceN(pick, count) {
    if (pick && pick.force_n != null && Number(pick.force_n) > 0) {
      return Number(pick.force_n);
    }
    return Number(activeForceN > 0 ? activeForceN : 196.13);
  }

  function computeTotalLoadForceN(picks) {
    if (!Array.isArray(picks) || picks.length === 0) {
      return Number(activeForceN > 0 ? activeForceN : 196.13);
    }
    var sum = 0;
    for (var i = 0; i < picks.length; i++) {
      sum += pickForceN(picks[i], picks.length);
    }
    return sum;
  }

  function updateLoadTotalSummary() {
    var list = activeLoadPicks || [];
    activeTotalForceN = computeTotalLoadForceN(list);
    activeTotalForceKg = activeTotalForceN / GRAVITY;

    if (lblForceLabel) {
      if (list.length >= 1) {
        lblForceLabel.textContent = activeForceUnit === 'kg' ? 'Berat Beban Baru' : 'Gaya Beban Baru';
      } else {
        lblForceLabel.textContent = activeForceUnit === 'kg' ? 'Berat Beban' : 'Gaya Beban';
      }
    }
    if (loadNewForceHint) {
      loadNewForceHint.classList.toggle('is-hidden', list.length < 1);
    }

    if (!loadTotalBar || !loadTotalText) return;
    if (list.length < 2) {
      loadTotalBar.classList.add('is-hidden');
      return;
    }
    loadTotalBar.classList.remove('is-hidden');
    var dispTotal = activeForceUnit === 'kg' ? activeTotalForceKg : activeTotalForceN;
    var unitTxt = activeForceUnit === 'kg' ? 'kg' : 'N';
    loadTotalText.textContent = 'Total: ' + formatCleanNumber(dispTotal) + ' ' + unitTxt + ' · ' + list.length + ' titik';
  }

  function normalizePicksList(singlePick, multiPicks) {
    if (Array.isArray(multiPicks)) return multiPicks.filter(function (p) { return Boolean(p && typeof p === 'object'); });
    if (singlePick && typeof singlePick === 'object') return [singlePick];
    return [];
  }

  var CHIP_DIR_OPTIONS = [
    ['-Z', '↓ -Z'],
    ['normal', '⊥ Bidang'],
    ['+X', '→ +X'],
    ['-X', '← -X'],
    ['+Y', '↙ +Y'],
    ['-Y', '↗ -Y'],
    ['+Z', '↑ +Z']
  ];

  function renderPickChips(containerEl, picks, callbackName, emptyAriaVerb, opts) {
    if (!Array.isArray(picks) || picks.length === 0) {
      containerEl.innerHTML = '';
      containerEl.dataset.chipsSig = '';
      containerEl.classList.add('is-hidden');
      containerEl.classList.remove('is-load-list');
      return;
    }
    var allowDir = Boolean(opts && opts.allowPerPickDirection);
    var allowForce = Boolean(opts && opts.allowPerPickForce);
    containerEl.classList.remove('is-hidden');
    containerEl.classList.toggle('is-load-list', allowForce);

    var structSig = picks.map(function (pick, idx) {
      var pickId = pick.id != null ? pick.id : (pick.pick_id != null ? pick.pick_id : (pick.entity_pid != null ? pick.entity_pid : idx));
      var prefix = pick.part_name ? (pick.part_name + ': ') : '';
      return String(pickId) + ':' + prefix + (pick.label || ('Titik ' + (idx + 1)));
    }).join('|') + '||' + (allowForce ? activeForceUnit : '');

    if (allowForce && containerEl.dataset.chipsSig === structSig && containerEl.children.length === picks.length) {
      for (var ui = 0; ui < picks.length; ui++) {
        var rowEl = containerEl.children[ui];
        var pItem = picks[ui];
        rowEl._pickRef = pItem;
        var fInp = rowEl.querySelector('.pick-chip-force');
        if (fInp && document.activeElement !== fInp) {
          var pN = pickForceN(pItem, picks.length);
          var dispV = activeForceUnit === 'kg' ? (pN / GRAVITY) : pN;
          fInp.value = formatCleanNumber(dispV);
        }
        var dSel = rowEl.querySelector('.pick-chip-dir');
        if (dSel && document.activeElement !== dSel) {
          dSel.value = (pItem.load_direction || pItem.direction || activeLoadDir || '-Z');
        }
      }
      return;
    }

    containerEl.innerHTML = '';
    containerEl.dataset.chipsSig = structSig;

    picks.forEach(function (pick, idx) {
      var chip = document.createElement('span');
      chip.className = 'pick-chip' + (allowForce ? ' is-load-item' : '');
      chip._pickRef = pick;
      var text = document.createElement('span');
      text.className = 'pick-chip-label';
      var prefix = pick.part_name ? (pick.part_name + ': ') : '';
      text.textContent = prefix + (pick.label || ('Titik ' + (idx + 1)));
      text.title = text.textContent;

      var pickId = pick.id != null ? pick.id : (pick.pick_id != null ? pick.pick_id : (pick.entity_pid != null ? pick.entity_pid : idx));

      var delBtn = document.createElement('button');
      delBtn.type = 'button';
      delBtn.className = 'pick-chip-remove';
      delBtn.textContent = '×';
      delBtn.setAttribute('aria-label', 'Hapus ' + emptyAriaVerb + ' ' + text.textContent);
      delBtn.title = 'Hapus titik ini';
      delBtn.addEventListener('click', function () {
        showBusyPill('Menghapus titik...');
        callRuby(callbackName, String(pickId));
      });

      if (allowForce) {
        var topRow = document.createElement('div');
        topRow.className = 'pick-chip-top';
        topRow.appendChild(text);
        topRow.appendChild(delBtn);

        var ctrlRow = document.createElement('div');
        ctrlRow.className = 'pick-chip-controls';

        var forceWrap = document.createElement('label');
        forceWrap.className = 'pick-chip-force-wrap';
        var forceInp = document.createElement('input');
        forceInp.type = 'number';
        forceInp.min = '0.1';
        forceInp.step = '5';
        forceInp.className = 'pick-chip-force';
        forceInp.setAttribute('aria-label', 'Berat beban untuk ' + text.textContent);
        var pForceN = pickForceN(pick, picks.length);
        var dispVal = activeForceUnit === 'kg' ? (pForceN / GRAVITY) : pForceN;
        forceInp.value = formatCleanNumber(dispVal);

        var unitSpan = document.createElement('span');
        unitSpan.className = 'pick-chip-unit';
        unitSpan.textContent = activeForceUnit === 'kg' ? 'kg' : 'N';

        forceInp.addEventListener('input', function () {
          var curPick = chip._pickRef || pick;
          var num = Number(String(forceInp.value || '').replace(',', '.'));
          if (Number.isFinite(num) && num > 0) {
            curPick.force_n = activeForceUnit === 'kg' ? (num * GRAVITY) : num;
            updateLoadTotalSummary();
            callRuby('set_load_pick_force', JSON.stringify({
              id: String(pickId),
              value: forceInp.value,
              unit: activeForceUnit,
              sync_ui: false
            }));
          }
        });
        forceInp.addEventListener('change', function () {
          callRuby('set_load_pick_force', JSON.stringify({
            id: String(pickId),
            value: forceInp.value,
            unit: activeForceUnit,
            sync_ui: true
          }));
        });

        forceWrap.appendChild(forceInp);
        forceWrap.appendChild(unitSpan);
        ctrlRow.appendChild(forceWrap);

        if (allowDir) {
          var dirSel = document.createElement('select');
          dirSel.className = 'pick-chip-dir';
          dirSel.setAttribute('aria-label', 'Arah dorongan untuk ' + text.textContent);
          dirSel.title = 'Ubah arah dorongan titik beban ini saja';
          CHIP_DIR_OPTIONS.forEach(function (pair) {
            var o = document.createElement('option');
            o.value = pair[0];
            o.textContent = pair[1];
            dirSel.appendChild(o);
          });
          dirSel.value = (pick.load_direction || pick.direction || activeLoadDir || '-Z');
          dirSel.addEventListener('change', function () {
            var curPick = chip._pickRef || pick;
            curPick.load_direction = dirSel.value;
            if (viewport) viewport.setPicks(activeSupportPicks, activeLoadPicks);
            callRuby('set_load_pick_direction', JSON.stringify({ id: String(pickId), direction: dirSel.value }));
          });
          ctrlRow.appendChild(dirSel);
        }

        chip.appendChild(topRow);
        chip.appendChild(ctrlRow);
      } else {
        chip.appendChild(text);
        if (allowDir) {
          var dirSelSimple = document.createElement('select');
          dirSelSimple.className = 'pick-chip-dir';
          dirSelSimple.setAttribute('aria-label', 'Arah dorongan untuk ' + text.textContent);
          dirSelSimple.title = 'Ubah arah dorongan titik beban ini saja';
          CHIP_DIR_OPTIONS.forEach(function (pair) {
            var o2 = document.createElement('option');
            o2.value = pair[0];
            o2.textContent = pair[1];
            dirSelSimple.appendChild(o2);
          });
          dirSelSimple.value = (pick.load_direction || pick.direction || activeLoadDir || '-Z');
          dirSelSimple.addEventListener('change', function () {
            pick.load_direction = dirSelSimple.value;
            if (viewport) viewport.setPicks(activeSupportPicks, activeLoadPicks);
            callRuby('set_load_pick_direction', JSON.stringify({ id: String(pickId), direction: dirSelSimple.value }));
          });
          chip.appendChild(dirSelSimple);
        }
        chip.appendChild(delBtn);
      }

      containerEl.appendChild(chip);
    });
  }

  function renderMultiPickState(statusEl, btnEl, picks, isPicking, emptyText) {
    statusEl.className = 'pick-status';
    btnEl.classList.remove('is-active');
    if (isPicking) {
      statusEl.textContent = 'Klik bidang di 3D (seret untuk putar)...';
      statusEl.classList.add('is-picking');
      btnEl.textContent = 'Selesai Pilih';
      btnEl.classList.add('is-active');
    } else if (picks.length === 1 && picks[0].label) {
      statusEl.textContent = '✓ ' + picks[0].label;
      statusEl.classList.add('is-set');
      btnEl.textContent = '+ Tambah di 3D';
    } else if (picks.length > 1) {
      statusEl.textContent = '✓ ' + picks.length + ' titik ditandai';
      statusEl.classList.add('is-set');
      btnEl.textContent = '+ Tambah di 3D';
    } else {
      statusEl.textContent = emptyText;
      btnEl.textContent = 'Tandai di 3D';
    }
  }

  function focusJointRow(jointId) {
    var id = String(jointId == null ? '' : jointId);
    var rows = jointsList.querySelectorAll('.joint-row');
    var target = null;
    for (var i = 0; i < rows.length; i++) {
      if (String(rows[i].getAttribute('data-joint-id')) === id) {
        target = rows[i];
        break;
      }
    }
    if (!target) return;
    Array.prototype.forEach.call(rows, function (row) { row.classList.remove('is-focused'); });
    target.classList.add('is-focused');
    target.scrollIntoView({ block: 'nearest', behavior: 'smooth' });
    if (jointsDrawer) jointsDrawer.classList.remove('is-hidden');
    var pair = target.querySelector('.joint-pair');
    viewportPickText.textContent = 'Sambungan: ' + (pair ? pair.textContent : id) + ' — klik × untuk mengabaikan';
  }

  function renderAssemblyPartsAndJoints(studio, setup) {
    studio = studio || {};
    setup = setup || {};
    var parts = Array.isArray(studio.parts) ? studio.parts : [];
    var joints = Array.isArray(studio.joints) ? studio.joints : [];
    var connectivity = studio.connectivity || null;
    var isAssembly = Boolean(studio.is_assembly || parts.length > 1);
    var showJointsDrawer = isAssembly || joints.length > 0;

    singleMaterialWrap.classList.toggle('is-hidden', isAssembly);
    assemblyPartsCard.classList.toggle('is-hidden', !isAssembly);
    jointsDrawer.classList.toggle('is-hidden', !showJointsDrawer);

    var disconnectedSet = {};
    var floatingNames = [];
    if (connectivity && connectivity.connected === false) {
      var dIds = connectivity.disconnected_part_ids || connectivity.floating_part_ids || [];
      if (Array.isArray(dIds)) dIds.forEach(function (id) { disconnectedSet[String(id)] = true; });
      if (Array.isArray(connectivity.disconnected_part_names)) floatingNames = connectivity.disconnected_part_names.slice();
    }

    if (isAssembly) {
      assemblyPartsPill.textContent = parts.length + ' bagian';
      if (selAllPartMaterials && document.activeElement !== selAllPartMaterials) {
        populateMaterialsGrouped(selAllPartMaterials, activeMaterialsCatalog, selAllPartMaterials.value || setup.material_id);
      }
      var matCatSig = activeMaterialsCatalog.map(function (m) { return m.id + ':' + m.name; }).join('|');
      var asmStructSig = parts.map(function (part, idx) {
        var pid = part.part_id != null ? part.part_id : (part.id != null ? part.id : (part.pid != null ? part.pid : idx));
        var pname = part.name || part.part_name || ('Bagian ' + (idx + 1));
        var isIgn = Boolean(part.ignored);
        var isFlt = Boolean(
          connectivity && connectivity.connected === false &&
          (disconnectedSet[String(pid)] || part.floating || part.disconnected || part.connected === false || part.is_connected === false)
        );
        return String(pid) + ':' + pname + ':' + (isIgn ? '1' : '0') + ':' + (isFlt ? '1' : '0');
      }).join('||') + '###' + matCatSig;

      if (assemblyPartsList.dataset.structSig === asmStructSig && assemblyPartsList.children.length === parts.length) {
        parts.forEach(function (part, idx) {
          var rowEl = assemblyPartsList.children[idx];
          var pname = part.name || part.part_name || ('Bagian ' + (idx + 1));
          var isIgn = Boolean(part.ignored);
          var pid = part.part_id != null ? part.part_id : (part.id != null ? part.id : (part.pid != null ? part.pid : idx));
          var isFlt = Boolean(
            connectivity && connectivity.connected === false &&
            (disconnectedSet[String(pid)] || part.floating || part.disconnected || part.connected === false || part.is_connected === false)
          );
          if (isFlt && floatingNames.indexOf(pname) < 0) floatingNames.push(pname);
          var matSel = rowEl.querySelector('.assembly-part-select');
          if (matSel) {
            matSel.disabled = isIgn;
            var targetMat = part.material_id || setup.material_id;
            if (targetMat && document.activeElement !== matSel && matSel.value !== targetMat) {
              matSel.value = targetMat;
            }
          }
        });
      } else {
        assemblyPartsList.innerHTML = '';
        assemblyPartsList.dataset.structSig = asmStructSig;
        parts.forEach(function (part, idx) {
          var pid = part.part_id != null ? part.part_id : (part.id != null ? part.id : (part.pid != null ? part.pid : idx));
          var pname = part.name || part.part_name || ('Bagian ' + (idx + 1));
          var isIgnored = Boolean(part.ignored);
          var isFloating = Boolean(
            connectivity && connectivity.connected === false &&
            (disconnectedSet[String(pid)] || part.floating || part.disconnected || part.connected === false || part.is_connected === false)
          );
          if (isFloating && floatingNames.indexOf(pname) < 0) floatingNames.push(pname);

          var row = document.createElement('div');
          row.className = 'assembly-part-row' + (isFloating ? ' is-floating' : '') + (isIgnored ? ' is-ignored' : '');

          var top = document.createElement('div');
          top.className = 'assembly-part-top';

          var nameWrap = document.createElement('div');
          nameWrap.className = 'assembly-part-name-wrap';
          var nameEl = document.createElement('span');
          nameEl.className = 'assembly-part-name';
          nameEl.textContent = pname;
          nameEl.title = pname;
          nameWrap.appendChild(nameEl);

          if (isFloating) {
            var floatBadge = document.createElement('span');
            floatBadge.className = 'mini-pill is-warn';
            floatBadge.textContent = 'Melayang';
            nameWrap.appendChild(floatBadge);
          } else if (isIgnored) {
            var ignBadge = document.createElement('span');
            ignBadge.className = 'mini-pill';
            ignBadge.textContent = 'Hiasan';
            nameWrap.appendChild(ignBadge);
          }

          var ignoreLabel = document.createElement('label');
          ignoreLabel.className = 'assembly-part-ignore';
          var ignoreChk = document.createElement('input');
          ignoreChk.type = 'checkbox';
          ignoreChk.checked = isIgnored;
          ignoreChk.setAttribute('aria-label', 'Abaikan atau jadikan hiasan untuk ' + pname);
          ignoreChk.addEventListener('change', function () {
            showBusyPill('Memperbarui daftar bagian...');
            callRuby('set_part_ignored', JSON.stringify({ part_id: pid, ignored: ignoreChk.checked }));
          });
          var ignoreText = document.createElement('span');
          ignoreText.textContent = 'Abaikan/Hiasan';
          ignoreLabel.appendChild(ignoreChk);
          ignoreLabel.appendChild(ignoreText);

          top.appendChild(nameWrap);
          top.appendChild(ignoreLabel);

          var matSelect = document.createElement('select');
          matSelect.className = 'assembly-part-select';
          matSelect.setAttribute('aria-label', 'Bahan untuk ' + pname);
          matSelect.disabled = isIgnored;
          populateMaterialsGrouped(matSelect, activeMaterialsCatalog, part.material_id || setup.material_id);
          matSelect.addEventListener('change', function () {
            showBusyPill('Mengganti bahan bagian...');
            callRuby('set_part_material', JSON.stringify({ part_id: pid, material_id: matSelect.value }));
          });

          row.appendChild(top);
          row.appendChild(matSelect);
          assemblyPartsList.appendChild(row);
        });
      }
    }

    if (showJointsDrawer) {
      jointsCountPill.textContent = joints.length + ' sambungan';
      if (bulkJointsBar) {
        bulkJointsBar.classList.toggle('is-hidden', joints.length <= 1);
      }
      var tolMm = studio.joint_tolerance_mm != null ? Number(studio.joint_tolerance_mm)
        : (setup.joint_tolerance_mm != null ? Number(setup.joint_tolerance_mm) : 1.5);
      if (Number.isFinite(tolMm)) {
        if (document.activeElement !== inpJointTolerance) inpJointTolerance.value = String(tolMm);
        jointToleranceVal.textContent = formatCleanNumber(tolMm) + ' mm';
      }

      if (connectivity && connectivity.connected === false) {
        connectivityPill.textContent = 'Ada Bagian Melayang';
        connectivityPill.className = 'mini-pill is-warn';
        connectivityWarning.classList.remove('is-hidden');
        connectivityWarning.textContent = connectivity.message ||
          ('Perhatian: bagian belum tersambung ke tumpuan (' +
            (floatingNames.length ? floatingNames.join(', ') : 'periksa celah sambungan') +
            '). Naikkan toleransi celah atau pakai Sambung Manual (2 Klik).');
      } else if (connectivity && connectivity.connected === true) {
        connectivityPill.textContent = 'Terhubung';
        connectivityPill.className = 'mini-pill';
        connectivityWarning.classList.add('is-hidden');
        connectivityWarning.textContent = '';
      } else {
        connectivityPill.classList.add('is-hidden');
        connectivityWarning.classList.add('is-hidden');
        connectivityWarning.textContent = '';
      }

      jointsList.innerHTML = '';
      if (joints.length === 0) {
        jointsList.innerHTML = '';
        jointsList.dataset.structSig = '';
        jointsList.classList.add('is-hidden');
        jointsEmpty.classList.remove('is-hidden');
      } else {
        jointsList.classList.remove('is-hidden');
        jointsEmpty.classList.add('is-hidden');
        var jointsStructSig = joints.map(function (joint, jIdx) {
          var jid = joint.joint_id != null ? joint.joint_id : (joint.id != null ? joint.id : jIdx);
          var pairTitle = (joint.part_a_name || joint.part_a_id || 'Bagian A') + ' ↔ ' + (joint.part_b_name || joint.part_b_id || 'Bagian B');
          var isMan = Boolean(joint.is_manual || joint.manual || joint.source === 'manual');
          var gTxt = joint.gap_mm != null ? String(joint.gap_mm) : '';
          return String(jid) + ':' + pairTitle + ':' + (isMan ? '1' : '0') + ':' + gTxt;
        }).join('||');

        if (jointsList.dataset.structSig === jointsStructSig && jointsList.children.length === joints.length) {
          joints.forEach(function (joint, jIdx) {
            var mSel = jointsList.children[jIdx].querySelector('.joint-mode-select');
            var targetMode = joint.mode || 'bonded';
            if (mSel && document.activeElement !== mSel && mSel.value !== targetMode) {
              mSel.value = targetMode;
            }
          });
        } else {
          jointsList.innerHTML = '';
          jointsList.dataset.structSig = jointsStructSig;
          joints.forEach(function (joint, jIdx) {
            var jid = joint.joint_id != null ? joint.joint_id : (joint.id != null ? joint.id : jIdx);
            var pairTitle = (joint.part_a_name || joint.part_a_id || 'Bagian A') + ' ↔ ' + (joint.part_b_name || joint.part_b_id || 'Bagian B');
            var isManual = Boolean(joint.is_manual || joint.manual || joint.source === 'manual');

            var jRow = document.createElement('div');
            jRow.className = 'joint-row';
            jRow.setAttribute('data-joint-id', String(jid));

            var jHead = document.createElement('div');
            jHead.className = 'joint-head';
            var pairSpan = document.createElement('span');
            pairSpan.className = 'joint-pair';
            pairSpan.textContent = pairTitle;
            pairSpan.title = pairTitle;
            jHead.appendChild(pairSpan);

            var headRight = document.createElement('span');
            headRight.className = 'joint-head-right';
            if (isManual) {
              var manualTag = document.createElement('span');
              manualTag.className = 'mini-pill';
              manualTag.textContent = 'Manual';
              headRight.appendChild(manualTag);
            }

            var delJointBtn = document.createElement('button');
            delJointBtn.type = 'button';
            delJointBtn.className = 'joint-del-btn';
            delJointBtn.textContent = '×';
            delJointBtn.setAttribute('aria-label', (isManual ? 'Hapus sambungan manual ' : 'Abaikan sambungan ') + pairTitle);
            delJointBtn.title = isManual ? 'Hapus sambungan manual' : 'Abaikan sambungan ini saat analisis';
            delJointBtn.addEventListener('click', function () {
              showBusyPill(isManual ? 'Menghapus sambungan...' : 'Mengabaikan sambungan...');
              callRuby(isManual ? 'remove_manual_joint' : 'remove_joint', String(jid));
            });
            headRight.appendChild(delJointBtn);
            jHead.appendChild(headRight);

            var jCtrl = document.createElement('div');
            jCtrl.className = 'joint-controls-row';
            var metaSpan = document.createElement('span');
            metaSpan.className = 'joint-meta';
            if (joint.gap_mm != null) {
              var g = Number(joint.gap_mm);
              metaSpan.textContent = g <= 0.05 ? 'Menempel' : ('Celah ' + formatCleanNumber(g) + ' mm');
            } else {
              metaSpan.textContent = isManual ? 'Sambungan manual' : 'Otomatis';
            }

            var modeSel = document.createElement('select');
            modeSel.className = 'joint-mode-select';
            modeSel.setAttribute('aria-label', 'Jenis sambungan ' + pairTitle);
            [
              { id: 'bonded', name: 'Lem / Sekrup Penuh' },
              { id: 'knockdown', name: 'Bongkar-Pasang' },
              { id: 'bracket', name: 'Siku Penguat Sudut' }
            ].forEach(function (optMeta) {
              var opt = document.createElement('option');
              opt.value = optMeta.id;
              opt.textContent = optMeta.name;
              modeSel.appendChild(opt);
            });
            modeSel.value = joint.mode || 'bonded';
            modeSel.addEventListener('change', function () {
              showBusyPill('Mengubah mode sambungan...');
              callRuby('set_joint_mode', JSON.stringify({ joint_id: jid, mode: modeSel.value }));
            });

            jCtrl.appendChild(metaSpan);
            jCtrl.appendChild(modeSel);
            jRow.appendChild(jHead);
            jRow.appendChild(jCtrl);
            jointsList.appendChild(jRow);
          });
        }
      }
    }

    if (viewport && viewport.setAssemblyState) {
      viewport.setAssemblyState({ parts: parts, joints: joints, connectivity: connectivity });
    }
  }

  function renderSolverBanner(solver) {
    if (!solver || (solver.available && !solver.installing)) {
      solverBanner.classList.add('is-hidden');
      return;
    }
    var installState = (solver.install_state || {}).state || 'idle';
    solverBanner.classList.remove('is-hidden');
    if (solver.installing || installState === 'running') {
      solverBannerTitle.textContent = 'Sedang memasang mesin hitung...';
      solverBannerDesc.textContent = (solver.install_state || {}).detail || 'Mengunduh paket mesin hitung portabel...';
      btnInstallSolver.disabled = true;
      btnInstallSolver.textContent = 'Memasang...';
    } else {
      solverBannerTitle.textContent = 'Mesin hitung belum terpasang';
      solverBannerDesc.textContent = ((solver.install_state || {}).state === 'failed' && solver.install_state.detail)
        ? solver.install_state.detail
        : (solver.message || 'Pasang sekali klik untuk mengaktifkan analisis 3D.');
      btnInstallSolver.disabled = false;
      btnInstallSolver.textContent = 'Pasang Mesin Hitung';
    }
  }

  function renderValidationErrorsOnly(validation, activeOverlapMsg) {
    if (!validation || validation.valid) {
      analyzeNotice.className = 'notice-box is-hidden';
      analyzeNotice.innerHTML = '';
      return;
    }
    var errs = Array.isArray(validation.errors) ? validation.errors.filter(function (e) {
      return !activeOverlapMsg || e !== activeOverlapMsg;
    }) : [];
    if (errs.length === 0) {
      analyzeNotice.className = 'notice-box is-hidden';
      analyzeNotice.innerHTML = '';
      return;
    }
    analyzeNotice.className = 'notice-box is-warn';
    analyzeNotice.innerHTML = '';
    var ul = document.createElement('ul');
    ul.className = 'notice-list';
    errs.forEach(function (errText) {
      var li = document.createElement('li');
      li.textContent = errText;
      ul.appendChild(li);
    });
    analyzeNotice.appendChild(ul);

    var joined = errs.join(' ').toLowerCase();
    if (joined.indexOf('impor') >= 0 || joined.indexOf('bahan') >= 0 || joined.indexOf('tersambung') >= 0) {
      setActiveStep('1');
    } else if (joined.indexOf('tumpuan') >= 0 || joined.indexOf('beban') >= 0 || joined.indexOf('menempel') >= 0) {
      setActiveStep('2');
    }
  }

  function syncLifetimeOptionSelectors(ltOptions) {
    if (!ltOptions || typeof ltOptions !== 'object') return;
    var rawUsage = ltOptions.usage_mode || ltOptions.usage_pattern;
    if (rawUsage && document.activeElement !== selLifetimeUsage) {
      var uMap = rawUsage === 'daily' ? 'cyclic' : rawUsage;
      if (uMap === 'cyclic' || uMap === 'static') selLifetimeUsage.value = uMap;
    }
    var rawCpd = ltOptions.cycles_per_day != null ? Number(ltOptions.cycles_per_day) : ltOptions.intensity;
    if (rawCpd != null && document.activeElement !== selLifetimeIntensity) {
      var iVal = '25';
      if (rawCpd === 'light' || Number(rawCpd) <= 15) iVal = '10';
      else if (rawCpd === 'intensive' || rawCpd === 'heavy' || Number(rawCpd) >= 60) iVal = '100';
      selLifetimeIntensity.value = iVal;
    }
    var rawEnv = ltOptions.environment;
    if (rawEnv && document.activeElement !== selLifetimeEnv) {
      var eMap = rawEnv === 'dry' ? 'dry_ac' : (rawEnv === 'humid' ? 'humid_normal' : rawEnv);
      if (eMap === 'dry_ac' || eMap === 'humid_normal') selLifetimeEnv.value = eMap;
    }
  }

  function renderPartsResultBreakdown(partsSummary) {
    if (!Array.isArray(partsSummary) || partsSummary.length <= 1) {
      partsResultCard.classList.add('is-hidden');
      partsResultList.innerHTML = '';
      return;
    }
    partsResultCard.classList.remove('is-hidden');
    partsResultPill.textContent = partsSummary.length + ' bagian';
    partsResultList.innerHTML = '';

    var sorted = partsSummary.slice().sort(function (a, b) {
      return Number(a.min_safety_factor || 999) - Number(b.min_safety_factor || 999);
    });
    sorted.forEach(function (part) {
      var sf = Number(part.min_safety_factor || 0);
      var isKritis = part.status_aman === 'KRITIS' || sf < 1.0;
      var row = document.createElement('div');
      row.className = 'part-res-row' + (isKritis ? ' is-kritis' : '');

      var info = document.createElement('div');
      info.className = 'part-res-info';
      var nm = document.createElement('span');
      nm.className = 'part-res-name';
      nm.textContent = part.name || 'Bagian';
      var sub = document.createElement('span');
      sub.className = 'part-res-sub';
      sub.textContent = (part.material_name || '') + ' · Lentur ' + formatCleanNumber(part.max_displacement_mm || 0) + ' mm';
      info.appendChild(nm);
      info.appendChild(sub);

      var sfPill = document.createElement('span');
      sfPill.className = 'part-res-sf';
      sfPill.textContent = (isKritis ? 'PATAH ' : 'AMAN ') + (sf >= 99 ? '>99×' : (sf.toFixed(2) + '×'));

      row.appendChild(info);
      row.appendChild(sfPill);
      partsResultList.appendChild(row);
    });
  }

  function renderAnalysisSection(analysis, validation, overlapWarn, setup, canAnalyze) {
    analysis = analysis || {};
    setup = setup || {};
    var state = analysis.state || 'idle';
    var result = analysis.result || null;
    var overlay = analysis.overlay || { has_result: false, metric: 'von_mises_mpa', scale_mode: 'auto', visible: false, load_factor: 1.0, playing: false };
    var isRunning = state === 'running';

    btnAnalyze.disabled = isRunning || !canAnalyze;
    btnAnalyze.classList.toggle('is-hidden', !canAnalyze && !isRunning);
    btnAnalyzeLabel.textContent = isRunning ? 'Menghitung…' : 'Jalankan analisis';
    btnCancelAnalyze.classList.toggle('is-hidden', !isRunning);
    var hasResult = Boolean(result && result.summary);
    simRow.classList.toggle('is-hidden', !hasResult);
    document.getElementById('export-drawer').classList.toggle('is-hidden', !hasResult);

    var surfMesh = analysis.surface_mesh || (result && result.surface_mesh) || null;
    var resId = analysis.result_id != null ? analysis.result_id : (result && result.summary ? 'inline' : null);

    if (hasResult) {
      var isFreshResult = (resId !== loadedResultId);
      var isStale = Boolean(analysis.stale);
      activeResultData = result;
      activeResultStale = isStale;
      var snap = analysis.setup_snapshot || null;
      resultSnapshotForceN = snap && snap.total_force_n != null ? Number(snap.total_force_n) : null;
      resultSnapshotForceKg = snap && snap.total_force_kg != null ? Number(snap.total_force_kg) : null;
      resultSnapshotMaterialName = snap && snap.material_name ? String(snap.material_name) : null;
      if (resultStaleBanner) {
        if (isStale) {
          resultStaleBanner.textContent = analysis.stale_reason || 'Pengaturan telah berubah sejak simulasi terakhir. Hitung ulang analisis agar hasil akurat dan ekspor aktif kembali.';
          resultStaleBanner.classList.remove('is-hidden');
        } else {
          resultStaleBanner.textContent = '';
          resultStaleBanner.classList.add('is-hidden');
        }
      }
      var s = result.summary;
      var frac = result.fracture || {};
      var sfVal = Number(s.min_safety_factor || 0);
      var critPct = frac.critical_load_percent != null
        ? Number(frac.critical_load_percent)
        : (s.critical_load_percent != null ? Number(s.critical_load_percent) : (sfVal * 100.0));

      resultEmptyCard.classList.add('is-hidden');
      resultVerdictCard.classList.remove('is-hidden');
      resultMetricsGrid.classList.remove('is-hidden');
      techDetailsDrawer.classList.remove('is-hidden');
      vizCard.classList.remove('is-hidden');
      viewportLegendCard.classList.remove('is-hidden');

      resMaxDisp.textContent = Number(s.max_displacement_mm || 0).toFixed(2);
      resDispPill.textContent = frac.is_large_deflection_capped
        ? 'Berhenti melar di batas patah'
        : ('Arah Z: ' + Number(s.min_displacement_z_mm || 0).toFixed(2) + ' mm');

      resSfMain.textContent = sfVal >= 99 ? '>99' : sfVal.toFixed(2);
      resSfPill.textContent = sfVal >= 1.0 ? 'Di atas batas aman 1,0×' : 'Di bawah batas aman 1,0×';

      resMaxVm.textContent = Number(s.max_von_mises_mpa || 0).toFixed(2) + ' MPa';
      if (rowP98Vm && resP98Vm) {
        if (s.nominal_p98_von_mises_mpa != null) {
          rowP98Vm.classList.remove('is-hidden');
          resP98Vm.textContent = Number(s.nominal_p98_von_mises_mpa).toFixed(2) + ' MPa';
        } else {
          rowP98Vm.classList.add('is-hidden');
        }
      }
      if (resSharpCornerNote) {
        if (s.sharp_corner_concentration) {
          var nomSfTxt = s.nominal_safety_factor != null ? (Number(s.nominal_safety_factor).toFixed(2) + '×') : 'lebih tinggi';
          resSharpCornerNote.textContent =
            'Lonjakan lokal di pojok tajam: tegangan puncak (' + Number(s.max_von_mises_mpa || 0).toFixed(1) +
            ' MPa) menumpuk sangat sempit di sudut tajam, sedangkan 98% penampang utama berada pada ' +
            Number(s.nominal_p98_von_mises_mpa || 0).toFixed(1) + ' MPa (cadangan penampang ' + nomSfTxt + ').';
          resSharpCornerNote.classList.remove('is-hidden');
        } else {
          resSharpCornerNote.textContent = '';
          resSharpCornerNote.classList.add('is-hidden');
        }
      }
      resVmPill.textContent = Number(s.safety_factor_limit_mpa || 0).toFixed(1) + ' MPa';
      if (rowBucklingSf && resBucklingSf) {
        if (s.buckling_factor != null) {
          rowBucklingSf.classList.remove('is-hidden');
          resBucklingSf.textContent = Number(s.buckling_factor).toFixed(2) + ' ×';
        } else {
          rowBucklingSf.classList.add('is-hidden');
        }
      }
      if (rowJointSf && resJointSf) {
        if (s.min_joint_safety_factor != null) {
          rowJointSf.classList.remove('is-hidden');
          resJointSf.textContent = Number(s.min_joint_safety_factor).toFixed(2) + ' ×';
        } else {
          rowJointSf.classList.add('is-hidden');
        }
      }
      var eqCheck = result.equilibrium_check || {};
      resEqErr.textContent = formatCleanNumber(eqCheck.force_error_percent || 0) + ' %';
      var si = result.solver_info || {};
      resSolverMeta.textContent = (si.mesher || 'Gmsh') + ' + ' + (si.engine || 'CalculiX') + (si.runtime_ms ? (' (' + (si.runtime_ms / 1000).toFixed(1) + ' dtk)') : '');

      var verdictKg = (resultSnapshotForceKg != null && resultSnapshotForceKg > 0) ? resultSnapshotForceKg : activeTotalForceKg;
      var capKg = verdictKg * sfVal;
      var extraWarns = [].concat(Array.isArray(result.warnings) ? result.warnings : [], Array.isArray(result.joint_warnings) ? result.joint_warnings : []);
      var mechWarn = extraWarns.find(function (w) { return String(w || '').toLowerCase().indexOf('tekuk') >= 0 || String(w || '').toLowerCase().indexOf('tercabut') >= 0; });
      if (sfVal < 1.0 || s.status_aman === 'KRITIS') {
        var isJointFailure = Boolean(frac && (frac.failure_cause === 'joint_failure' || frac.mode === 'joint_separation'));
        resultVerdictCard.className = 'verdict-card is-kritis';
        if (isJointFailure) {
          resultVerdictBadge.textContent = '⚠ TIDAK KUAT — SAMBUNGAN BERISIKO LEPAS';
          resultVerdictText.textContent =
            'Beban uji (' + formatCleanNumber(verdictKg) + ' kg) melampaui kekuatan sambungan (papan aman, lentur asli ' +
            Number(s.max_displacement_mm || 0).toFixed(2) + ' mm). Mulai kritis saat mencapai ~' +
            formatCleanNumber(capKg) + ' kg (' + formatCleanNumber(critPct) + '% beban).';
          resCriticalBanner.textContent = mechWarn || ('Mulai kritis pada ' + formatCleanNumber(critPct) + '% beban (~' + formatCleanNumber(capKg) + ' kg). Animasi 3D menunjukkan bagian yang lepas; pin dipakai hanya jika animasi tidak tersedia.');
        } else {
          resultVerdictBadge.textContent = '⚠ TIDAK KUAT — AKAN PATAH';
          resultVerdictText.textContent =
            'Beban uji (' + formatCleanNumber(verdictKg) + ' kg) melampaui kekuatan bahan/struktur. Mulai kritis saat baru mencapai ~' +
            formatCleanNumber(capKg) + ' kg (' + formatCleanNumber(critPct) + '% beban).';
          resCriticalBanner.textContent = mechWarn || ('Mulai kritis pada ' + formatCleanNumber(critPct) + '% beban (~' + formatCleanNumber(capKg) + ' kg). Gambar 3D menampilkan ilustrasi zona lemah agar mudah diperiksa.');
        }
        resCriticalBanner.classList.remove('is-hidden');
      } else if (sfVal < 1.5) {
        resultVerdictCard.className = 'verdict-card is-warn';
        resultVerdictBadge.textContent = '⚠ HATI-HATI — MENDEKATI BATAS';
        resultVerdictText.textContent =
          'Masih mampu menahan ' + formatCleanNumber(verdictKg) + ' kg, tetapi cadangan kekuatannya tipis (' + sfVal.toFixed(2) + '×). Disarankan menebalkan papan.';
        resCriticalBanner.textContent = mechWarn || '';
        resCriticalBanner.classList.toggle('is-hidden', !mechWarn);
      } else {
        resultVerdictCard.className = 'verdict-card';
        resultVerdictBadge.textContent = '✓ AMAN DIPAKAI';
        resultVerdictText.textContent =
          'Struktur kuat menahan ' + formatCleanNumber(verdictKg) + ' kg dengan perkiraan daya tahan hingga ~' + formatCleanNumber(capKg) + ' kg (' + sfVal.toFixed(2) + '× batas aman).';
        resCriticalBanner.textContent = '';
        resCriticalBanner.classList.add('is-hidden');
      }

      renderPartsResultBreakdown(result.parts_summary);

      chkOverlayVisible.checked = Boolean(overlay.visible);
      activeMetric = overlay.metric || activeMetric || 'von_mises_mpa';
      activeScaleMode = overlay.scale_mode || activeScaleMode || 'auto';
      metricButtons.forEach(function (b) { b.classList.toggle('is-active', b.dataset.metric === activeMetric); });
      scaleButtons.forEach(function (b) { b.classList.toggle('is-active', b.dataset.scale === activeScaleMode); });

      var metricRange = ((result.legend || {}).metrics || {})[activeMetric] || {};
      var isInverted = activeMetric === 'safety_factor';
      vpLegendGradient.classList.toggle('is-inverted', isInverted);
      vpLegendMin.textContent = formatCleanNumber(metricRange.min != null ? metricRange.min : 0);
      vpLegendMax.textContent = formatCleanNumber(metricRange.max != null ? metricRange.max : 0);
      vpLegendTitle.textContent = (metricRange.title || 'Skala') + (metricRange.unit ? ' (' + metricRange.unit + ')' : '');

      simRow.classList.remove('is-disabled');
      simSlider.disabled = false;
      btnSimPlay.disabled = false;
      btnSimReset.disabled = false;
      btnExportVideo.disabled = videoExporting || isStale;
      btnExportReport.disabled = videoExporting || isStale;
      [selLifetimeUsage, selLifetimeIntensity, selLifetimeEnv].forEach(function (el) {
        if (el) el.disabled = isStale;
      });

      syncLifetimeOptionSelectors(setup.lifetime_options || (result.lifetime && (result.lifetime.options || result.lifetime)));

      if (viewport) {
        viewport.setVisualization(activeMetric, activeScaleMode);
        viewport.setGhostVisible(ghostVisible);
        var timelinePts = getTimelinePoints();
        if (surfMesh && isFreshResult) {
          loadedResultId = resId;
          if (loadingMode === 'analysis') {
            stopAnalysisElapsedTimer();
            showLoadingOverlay('analysis', {
              percent: 94,
              indeterminate: false,
              title: 'Merender tampilan kontur 3D...',
              detail: 'Menyiapkan warna tegangan & animasi lendutan...',
              cancelable: false
            });
            window.requestAnimationFrame(function () {
              viewport.setSurfaceMesh(surfMesh, result);
              viewport.setLoadFactor(1.0);
              timelineIndex = 0;
              viewport.setTimelinePoints(timelinePts);
              if (simMode === 'timeline') {
                if (timelinePts && timelinePts.length > 0) applyTimelinePoint(timelineIndex, gpuPlaying);
              } else {
                updatePlayFactorDom(1.0, gpuPlaying);
              }
              hideLoadingOverlay();
              syncCrackHud();
            });
          } else {
            viewport.setSurfaceMesh(surfMesh, result);
            viewport.setLoadFactor(1.0);
            timelineIndex = 0;
          }
        } else if (loadingMode === 'analysis' && state !== 'running') {
          hideLoadingOverlay();
        }
        viewport.setTimelinePoints(timelinePts);
        if (simMode === 'timeline') {
          renderLifetimeSummaryCard();
          if (timelinePts.length > 0) {
            simSlider.min = '0';
            simSlider.max = String(timelinePts.length - 1);
            applyTimelinePoint(timelineIndex, gpuPlaying);
          }
        } else {
          updatePlayFactorDom(viewport.getLoadFactor(), gpuPlaying);
        }
      } else if (loadingMode === 'analysis' && state !== 'running') {
        hideLoadingOverlay();
      }
      syncCrackHud();
      if (isFreshResult) {
        loadedResultId = resId;
        setActiveStep('3');
      }
    } else {
      activeResultData = null;
      activeResultStale = false;
      resultSnapshotForceN = null;
      resultSnapshotForceKg = null;
      resultSnapshotMaterialName = null;
      if (resultStaleBanner) {
        resultStaleBanner.textContent = '';
        resultStaleBanner.classList.add('is-hidden');
      }
      loadedResultId = null;
      gpuPlaying = false;
      if (viewport) {
        viewport.setPlaying(false);
        viewport.setSurfaceMesh(null, null);
      }
      resultEmptyCard.classList.remove('is-hidden');
      resultVerdictCard.classList.add('is-hidden');
      resultMetricsGrid.classList.add('is-hidden');
      partsResultCard.classList.add('is-hidden');
      techDetailsDrawer.classList.add('is-hidden');
      resMaxDisp.textContent = '—';
      resDispPill.textContent = 'Menunggu Hitung';
      resSfMain.textContent = '—';
      resMaxVm.textContent = '— MPa';
      resVmPill.textContent = '— MPa';
      resCriticalBanner.textContent = '';
      resCriticalBanner.classList.add('is-hidden');
      vizCard.classList.add('is-hidden');
      hudStatusPill.classList.add('is-hidden');
      hudMetricsPill.classList.add('is-hidden');
      hudCrackPill.classList.add('is-hidden');
      viewportLegendCard.classList.add('is-hidden');
      simRow.classList.add('is-disabled');
      simSlider.disabled = true;
      btnSimPlay.disabled = true;
      btnSimReset.disabled = true;
      btnExportVideo.disabled = true;
      btnExportReport.disabled = true;
      renderLifetimeSummaryCard();
    }

    if (isRunning) {
      analyzeNotice.className = 'notice-box';
      analyzeNotice.textContent = analysis.status_text || 'Menghitung kekuatan struktur...';
      if (loadingMode !== 'analysis') {
        analysisLastPhase = analysis.status_text || 'Menghitung kekuatan struktur...';
        showLoadingOverlay('analysis', {
          indeterminate: true,
          percentText: 'Proses',
          title: analysisLastPhase,
          detail: 'Mesin hitung sedang memproses beban & tegangan 3D...',
          cancelable: true
        });
        startAnalysisElapsedTimer();
      }
    } else {
      if (loadingMode === 'analysis' && !(hasResult && surfMesh && isFreshResult)) {
        hideLoadingOverlay();
      }
      if (analysis.error) {
        analyzeNotice.className = 'notice-box is-warn';
        analyzeNotice.textContent = analysis.error;
      } else if (analysis.status_text && state === 'cancelled') {
        analyzeNotice.className = 'notice-box';
        analyzeNotice.textContent = analysis.status_text;
      } else {
        renderValidationErrorsOnly(validation, overlapWarn);
      }
    }
  }

  function scrollToSelectedPart() {
    if (!partsDrawer.open) return;
    var selectedEl = partsList.querySelector('.part-row-wrap.is-selected');
    if (selectedEl && typeof selectedEl.scrollIntoView === 'function') {
      selectedEl.scrollIntoView({ block: 'nearest' });
    }
  }

  function renderNamingSection(data) {
    var naming = data.naming || {};
    var selectedPids = Array.isArray(naming.selected_pids) ? naming.selected_pids : [];
    var selectedValidCount = Number(naming.selected_valid_count || selectedPids.length || 0);
    var selectionKey = selectedPids.slice().sort().join(',');
    var selectionChanged = selectionKey !== lastSelectionKey;
    var renameScope = naming.rename_scope === 'selected_only' ? 'selected_only' : 'all_same_size';

    badge.classList.toggle('is-unnamed', Boolean(data.ok && !data.has_name));

    if (selectedValidCount >= 1) {
      renameBlock.classList.remove('is-hidden');
      if (selectedValidCount >= 2) {
        if (selectionChanged) inpPartName.value = '';
        inpPartName.placeholder = 'Ketik nama untuk ' + selectedValidCount + ' bagian';
        btnScopeAll.disabled = true;
        btnScopeAll.classList.remove('is-active');
        btnScopeSelected.disabled = false;
        btnScopeSelected.classList.add('is-active');
        btnScopeSelected.textContent = 'Hanya yang Dipilih (' + selectedValidCount + ')';
        renameMeta.textContent = selectedValidCount + ' bagian terpilih akan dinamai urut.';
      } else {
        if (selectionChanged || document.activeElement !== inpPartName) inpPartName.value = data.display_name || '';
        inpPartName.placeholder = 'Ketik nama bagian, mis. Kaki Meja';
        btnScopeAll.disabled = false;
        btnScopeSelected.disabled = false;
        btnScopeSelected.textContent = 'Hanya yang Dipilih';
        btnScopeAll.classList.toggle('is-active', renameScope === 'all_same_size');
        btnScopeSelected.classList.toggle('is-active', renameScope === 'selected_only');
        renameMeta.textContent = renameScope === 'selected_only' ? 'Hanya menamai 1 bagian ini saja.' : 'Semua ukuran sama ikut dirapikan otomatis.';
      }
    } else {
      renameBlock.classList.add('is-hidden');
    }
    lastSelectionKey = selectionKey;

    var feedback = naming.feedback;
    if (feedback && feedback.message) {
      namingNotice.className = 'notice-box' + (feedback.kind === 'ok' ? ' is-ok' : (feedback.kind === 'warn' ? ' is-warn' : ''));
      namingNotice.textContent = feedback.message;
    } else {
      namingNotice.className = 'notice-box is-hidden';
      namingNotice.textContent = '';
    }

    var totalCount = Number(naming.total_count || 0);
    var unnamedCount = Number(naming.unnamed_count || 0);
    partsCountPill.textContent = totalCount + ' bagian';
    if (unnamedCount > 0) {
      partsUnnamedPill.textContent = unnamedCount + ' kosong';
      partsUnnamedPill.classList.remove('is-hidden');
    } else {
      partsUnnamedPill.classList.add('is-hidden');
    }
    partsSelectedInfo.textContent = selectedValidCount + ' dipilih';
    btnSelectAll.disabled = totalCount === 0 || Boolean(naming.all_selected);
    btnClearSelect.disabled = selectedValidCount === 0;

    var parts = Array.isArray(naming.parts) ? naming.parts : [];
    if (parts.length === 0) {
      partsList.innerHTML = '';
      partsList.dataset.sig = '';
      partsList.classList.add('is-hidden');
      partsEmpty.classList.remove('is-hidden');
      return;
    }
    partsList.classList.remove('is-hidden');
    partsEmpty.classList.add('is-hidden');

    var namingListSig = parts.map(function (p) {
      return String(p.pid) + ':' + (p.name || '') + ':' + (p.has_name ? '1' : '0') + ':' + (p.dimensions_label || '') + ':' + (p.is_selected ? '1' : '0');
    }).join('||');
    if (partsList.dataset.sig === namingListSig && partsList.children.length === parts.length) {
      return;
    }
    partsList.innerHTML = '';
    partsList.dataset.sig = namingListSig;

    parts.forEach(function (part) {
      var wrap = document.createElement('div');
      wrap.className = 'part-row-wrap' + (part.is_selected ? ' is-selected' : '');

      var check = document.createElement('input');
      check.type = 'checkbox';
      check.className = 'part-check';
      check.checked = Boolean(part.is_selected);
      check.addEventListener('click', function (event) {
        event.stopPropagation();
        callRuby('toggle_part_selection', String(part.pid));
      });

      var rowBtn = document.createElement('button');
      rowBtn.type = 'button';
      rowBtn.className = 'part-row-btn';

      var mainWrap = document.createElement('span');
      mainWrap.className = 'part-row-main';
      var nameSpan = document.createElement('span');
      nameSpan.className = 'part-name' + (part.has_name ? '' : ' is-unnamed');
      nameSpan.textContent = part.has_name ? part.name : 'Belum Dinamai';
      mainWrap.appendChild(nameSpan);

      var dimsSpan = document.createElement('span');
      dimsSpan.className = 'part-dims';
      dimsSpan.textContent = part.dimensions_label || '';

      rowBtn.appendChild(mainWrap);
      rowBtn.appendChild(dimsSpan);
      rowBtn.addEventListener('click', function () { callRuby('select_part', String(part.pid)); });

      wrap.appendChild(check);
      wrap.appendChild(rowBtn);
      partsList.appendChild(wrap);
    });
  }

  function renderStudioSection(studio, fallbackData) {
    studio = studio || {};
    hasStudioModel = Boolean(studio.has_model || (studio.mesh && Array.isArray(studio.mesh.vertices_mm)));
    btnImportSketchUp.classList.toggle('is-hidden', !hasStudioModel);
    btnImportStl.classList.toggle('is-hidden', !hasStudioModel);
    sourcePill.classList.toggle('is-hidden', !hasStudioModel);
    renderStudioErrorBanner(studio.error);
    if (studioUnitBanner) {
      var bannerMsg = '';
      if (studio.geometry_stale) {
        bannerMsg = 'Geometri model di SketchUp telah diubah sejak terakhir diimpor. Klik Impor Pilihan untuk menyegarkan model 3D.';
      } else if (studio.unit_hint) {
        bannerMsg = String(studio.unit_hint);
      }
      if (bannerMsg) {
        studioUnitBanner.textContent = bannerMsg;
        studioUnitBanner.classList.remove('is-hidden');
      } else {
        studioUnitBanner.textContent = '';
        studioUnitBanner.classList.add('is-hidden');
      }
    }

    if (hasStudioModel) {
      viewportEmpty.classList.add('is-hidden');
      activeStudioName = studio.part_name || fallbackData.display_name || 'Model Studio';
      var srcTag = studio.source === 'stl' ? 'Berkas STL' : 'SketchUp';
      sourcePill.textContent = activeStudioName + ' · ' + srcTag;
      sourcePill.classList.add('is-active');

      if (viewport && studio.mesh && studio.model_version !== loadedModelVersion) {
        loadedModelVersion = studio.model_version != null ? studio.model_version : 'inline';
        viewport.setStudioModel(studio.mesh, studio);
      }
    } else {
      viewportEmpty.classList.remove('is-hidden');
      sourcePill.textContent = 'Belum ada model';
      sourcePill.classList.remove('is-active');
      if (loadedModelVersion !== null && viewport) {
        loadedModelVersion = null;
        viewport.setStudioModel(null);
      }
    }
  }

  // ============================================================================
  // AUTODESK INVENTOR-STYLE MATERIAL LIBRARY & EDITOR MODAL
  // ============================================================================
  function toMpa(valStr, unit) {
    var num = Number(String(valStr || '').replace(',', '.'));
    if (!Number.isFinite(num)) return NaN;
    if (unit === 'GPa') return num * 1000.0;
    if (unit === 'kPa') return num * 0.001;
    if (unit === 'kgcm2') return num * 0.0980665;
    return num;
  }

  function toKgM3(valStr, unit) {
    var num = Number(String(valStr || '').replace(',', '.'));
    if (!Number.isFinite(num)) return NaN;
    return unit === 'gcm3' ? num * 1000.0 : num;
  }

  function computeFormPhysics() {
    var eMpa = toMpa(matFE.value, matUE.value);
    var nu = Number(String(matFNu.value || '').replace(',', '.'));
    var rho = toKgM3(matFRho.value, matURho.value);
    var bend = toMpa(matFBend.value, matUBend.value);
    var yld = toMpa(matFYield.value, matUYield.value);
    var ult = toMpa(matFUlt.value, matUUlt.value);
    var gMpa = (Number.isFinite(eMpa) && eMpa > 0 && Number.isFinite(nu) && nu > -1 && nu < 0.5)
      ? (eMpa / (2.0 * (1.0 + nu)))
      : NaN;

    matCE.textContent = Number.isFinite(eMpa) ? ('= ' + formatCleanNumber(eMpa) + ' MPa') : '= —';
    matCRho.textContent = Number.isFinite(rho) ? ('= ' + formatCleanNumber(rho) + ' kg/m³') : '= —';
    matCBend.textContent = Number.isFinite(bend) ? ('= ' + formatCleanNumber(bend) + ' MPa') : '= —';
    matCYield.textContent = Number.isFinite(yld) ? ('= ' + formatCleanNumber(yld) + ' MPa') : '= —';
    matCUlt.textContent = Number.isFinite(ult) ? ('= ' + formatCleanNumber(ult) + ' MPa') : '= —';
    matFG.value = Number.isFinite(gMpa) ? (formatCleanNumber(gMpa) + ' MPa') : 'Tidak valid';

    return {
      eMpa: eMpa, nu: nu, gMpa: gMpa, rho: rho,
      bend: bend, yld: yld, ult: ult,
      k1: Number(String(matFK1.value || '0').replace(',', '.')),
      k2: Number(String(matFK2.value || '0').replace(',', '.'))
    };
  }

  function validateMatlibForm() {
    var phys = computeFormPhysics();
    if (matlibEditMode === 'view') {
      matlibErrors.classList.add('is-hidden');
      matlibWarnings.classList.add('is-hidden');
      return true;
    }
    var errs = [];
    var warns = [];
    var nm = matFName.value.trim();
    var src = matFSource.value.trim();
    var cat = matFCategory.value;
    var catMeta = CATEGORY_DEFAULTS[cat] || CATEGORY_DEFAULTS.engineered_wood;

    if (!nm) errs.push('Nama bahan wajib diisi.');
    if (!src) errs.push('Sumber data / acuan wajib diisi (contoh: Brosur Pabrik / SNI).');
    if (!Number.isFinite(phys.eMpa) || phys.eMpa < 10 || phys.eMpa > 1000000) {
      errs.push('Modulus Elastisitas (E) wajib 10 – 1.000.000 MPa.');
    }
    if (!Number.isFinite(phys.nu) || phys.nu < 0.05 || phys.nu > 0.49) {
      errs.push('Rasio Poisson (ν) wajib antara 0,05 hingga 0,49.');
    }
    if (!Number.isFinite(phys.rho) || phys.rho < 50 || phys.rho > 25000) {
      errs.push('Berat Jenis wajib 50 – 25.000 kg/m³ (tidak boleh 0).');
    }
    if (!Number.isFinite(phys.bend) || phys.bend < 0.5 || phys.bend > 5000) {
      errs.push('Kuat Lentur (MOR) wajib 0,5 – 5.000 MPa.');
    }
    if (!Number.isFinite(phys.yld) || phys.yld < 0.5 || phys.yld > 5000) {
      errs.push('Batas Luluh (Yield) wajib 0,5 – 5.000 MPa.');
    }
    if (!Number.isFinite(phys.ult) || phys.ult < phys.yld || phys.ult > 8000) {
      errs.push('Kuat Tarik Maksimum (UTS) wajib >= Batas Luluh.');
    }
    if (!Number.isFinite(phys.k1) || phys.k1 < 0 || phys.k1 > 5) {
      errs.push('Faktor Rayapan SC1 wajib 0 – 5.');
    } else if (!Number.isFinite(phys.k2) || phys.k2 < phys.k1 || phys.k2 > 6) {
      errs.push('Faktor Rayapan SC2 wajib >= SC1 dan maksimal 6.');
    }

    if (nm) {
      var editId = matlibEditMode === 'edit' ? matlibSelectedId : '';
      var dup = activeMaterialsCatalog.find(function (m) {
        return m.name.trim().toLowerCase() === nm.toLowerCase() && m.id !== editId;
      });
      if (dup) errs.push('Nama "' + nm + '" sudah ada di pustaka. Gunakan nama lain.');
    }

    if (Number.isFinite(phys.eMpa) && (phys.eMpa < catMeta.eMin * 0.4 || phys.eMpa > catMeta.eMax * 2.5)) {
      warns.push('Modulus E (' + formatCleanNumber(phys.eMpa) + ' MPa) di luar rentang umum ' + catMeta.label + '. Pastikan angkanya sesuai brosur.');
    }
    if (Number.isFinite(phys.rho) && (phys.rho < catMeta.rhoMin * 0.5 || phys.rho > catMeta.rhoMax * 1.8)) {
      warns.push('Berat Jenis (' + formatCleanNumber(phys.rho) + ' kg/m³) tidak lazim untuk ' + catMeta.label + '.');
    }
    if (Number.isFinite(phys.bend) && (phys.bend < catMeta.morMin * 0.35 || phys.bend > catMeta.morMax * 2.5)) {
      warns.push('Batas Kuat (' + formatCleanNumber(phys.bend) + ' MPa) tidak lazim untuk ' + catMeta.label + '.');
    }

    if (errs.length) {
      matlibErrors.classList.remove('is-hidden');
      matlibErrors.textContent = errs.join(' ');
    } else {
      matlibErrors.classList.add('is-hidden');
    }
    if (warns.length) {
      matlibWarnings.classList.remove('is-hidden');
      matlibWarnings.textContent = warns.join(' ');
    } else {
      matlibWarnings.classList.add('is-hidden');
    }

    matlibBtnSave.disabled = errs.length > 0;
    return errs.length === 0;
  }

  function setMatlibInputsReadonly(isReadonly) {
    [matFName, matFSource, matFDesc, matFE, matFNu, matFRho, matFBend, matFYield, matFUlt, matFK1, matFK2].forEach(function (el) {
      el.readOnly = isReadonly;
    });
    [matFCategory, matFCriterion].forEach(function (el) {
      el.disabled = isReadonly;
    });
    matlibLockBanner.classList.toggle('is-hidden', !isReadonly);
    matlibAiBox.classList.toggle('is-hidden', isReadonly);
    matlibBtnSave.classList.toggle('is-hidden', isReadonly);
    matlibBtnDelete.classList.toggle('is-hidden', isReadonly || matlibEditMode === 'new');
    matlibBtnApply.classList.toggle('is-hidden', matlibEditMode === 'new');
  }

  function updateMatlibModelBadge(category) {
    if (!matlibModelBadge) return;
    var cat = String(category || '').toLowerCase();
    if (cat === 'solid_wood' || cat === 'kayu_solid') {
      matlibModelBadge.textContent = 'Model: Ortotropik Serat Kayu';
    } else if (cat === 'brittle_glass_stone' || cat === 'brittle' || cat === 'glass_stone') {
      matlibModelBadge.textContent = 'Model: Getas (Rankine Tarik)';
    } else if (cat === 'fibreboard' || cat === 'engineered_wood') {
      matlibModelBadge.textContent = 'Model: Panel (VM + Batas Tarik)';
    } else {
      matlibModelBadge.textContent = 'Model: Isotropik Linear';
    }
  }

  function populateMatlibForm(mat, mode) {
    matlibEditMode = mode;
    var isView = (mode === 'view');
    matFName.value = mat ? (mat.name || '') : '';
    matFCategory.value = (mat && mat.category) || 'engineered_wood';
    matFSource.value = mat ? (mat.source || '') : '';
    matFDesc.value = mat ? (mat.description || '') : '';

    matUE.value = 'MPa';
    matURho.value = 'kgm3';
    matUBend.value = 'MPa';
    matUYield.value = 'MPa';
    matUUlt.value = 'MPa';

    matFE.value = mat && mat.elastic_modulus_mpa != null ? String(mat.elastic_modulus_mpa) : '';
    matFNu.value = mat && mat.poisson_ratio != null ? String(mat.poisson_ratio) : '0.35';
    matFRho.value = mat && mat.density_kg_m3 != null ? String(mat.density_kg_m3) : '';
    matFBend.value = mat && mat.bending_strength_mpa != null ? String(mat.bending_strength_mpa) : '';
    matFYield.value = mat && (mat.yield_strength_mpa != null ? mat.yield_strength_mpa : mat.bending_strength_mpa) != null
      ? String(mat.yield_strength_mpa != null ? mat.yield_strength_mpa : mat.bending_strength_mpa)
      : '';
    matFUlt.value = mat && (mat.ultimate_strength_mpa != null ? mat.ultimate_strength_mpa : mat.bending_strength_mpa) != null
      ? String(mat.ultimate_strength_mpa != null ? mat.ultimate_strength_mpa : mat.bending_strength_mpa)
      : '';
    matFCriterion.value = (mat && mat.safety_criterion) || (CATEGORY_DEFAULTS[matFCategory.value] || CATEGORY_DEFAULTS.engineered_wood).crit;
    matFK1.value = mat && mat.k_def_sc1 != null ? String(mat.k_def_sc1) : String((CATEGORY_DEFAULTS[matFCategory.value] || CATEGORY_DEFAULTS.engineered_wood).k1);
    matFK2.value = mat && mat.k_def_sc2 != null ? String(mat.k_def_sc2) : String((CATEGORY_DEFAULTS[matFCategory.value] || CATEGORY_DEFAULTS.engineered_wood).k2);

    if (mode === 'new') {
      matlibDetailBadge.textContent = 'Buat Bahan Baru (Pustaka Pribadi)';
    } else if (isView) {
      matlibDetailBadge.textContent = 'Bawaan Terkunci 🔒';
    } else {
      matlibDetailBadge.textContent = 'Pustaka Pribadi ★ (Bisa Disunting)';
    }
    setMatlibInputsReadonly(isView);
    updateMatlibModelBadge(matFCategory.value);
    validateMatlibForm();
  }

  function renderMatlibList() {
    var q = (matlibSearch.value || '').trim().toLowerCase();
    matlibList.innerHTML = '';

    var filtered = activeMaterialsCatalog.filter(function (m) {
      if (matlibFilter === 'builtin' && m.builtin === false) return false;
      if (matlibFilter === 'custom' && m.builtin !== false) return false;
      if (!q) return true;
      return (m.name + ' ' + (m.source || '') + ' ' + (m.group_label || '')).toLowerCase().indexOf(q) >= 0;
    });

    if (!filtered.length) {
      var emptyP = document.createElement('p');
      emptyP.className = 'parts-empty';
      emptyP.textContent = matlibFilter === 'custom' ? 'Belum ada bahan di Pustaka Pribadi. Klik Buat Baru atau Duplikat.' : 'Tidak ada bahan yang cocok.';
      matlibList.appendChild(emptyP);
      return;
    }

    var grouped = {};
    filtered.forEach(function (m) {
      var gk = m.group_key || (m.builtin === false ? 'pustaka_pribadi' : 'papan_olahan');
      if (!grouped[gk]) grouped[gk] = [];
      grouped[gk].push(m);
    });

    GROUP_ORDER.forEach(function (gMeta) {
      var items = grouped[gMeta.key];
      if (!items || !items.length) return;
      var hdr = document.createElement('div');
      hdr.className = 'matlib-group-hdr';
      hdr.textContent = gMeta.label + ' (' + items.length + ')';
      matlibList.appendChild(hdr);

      items.forEach(function (m) {
        var btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'matlib-item' + (m.id === matlibSelectedId && matlibEditMode !== 'new' ? ' is-selected' : '');

        var top = document.createElement('div');
        top.className = 'matlib-item-top';
        var nameSpan = document.createElement('span');
        nameSpan.className = 'matlib-item-name';
        nameSpan.textContent = (m.builtin === false ? '★ ' : '🔒 ') + m.name;
        top.appendChild(nameSpan);

        var meta = document.createElement('div');
        meta.className = 'matlib-item-meta';
        meta.textContent = 'E ' + Math.round(m.elastic_modulus_mpa) + ' MPa · Batas ' + Math.round(m.bending_strength_mpa) + ' MPa · ' + Math.round(m.density_kg_m3) + ' kg/m³';

        btn.appendChild(top);
        btn.appendChild(meta);
        btn.addEventListener('click', function () {
          matlibSelectedId = m.id;
          matlibIoNotice.classList.add('is-hidden');
          populateMatlibForm(m, m.builtin === false ? 'edit' : 'view');
          renderMatlibList();
        });
        matlibList.appendChild(btn);
      });
    });
  }

  function openMaterialLibraryModal(targetPartId) {
    matlibTargetPartId = targetPartId || null;
    matlibSelectedId = activeMaterialId || (activeMaterialsCatalog[0] && activeMaterialsCatalog[0].id) || 'multipleks_20';
    var sel = activeMaterialsCatalog.find(function (m) { return m.id === matlibSelectedId; }) || activeMaterialsCatalog[0];
    matlibIoNotice.classList.add('is-hidden');
    matlibAiCopyStatus.textContent = '';
    matlibAiParseStatus.textContent = '';
    populateMatlibForm(sel, (sel && sel.builtin === false) ? 'edit' : 'view');
    renderMatlibList();
    matlibModal.classList.remove('is-hidden');
  }

  function closeMaterialLibraryModal() {
    matlibModal.classList.add('is-hidden');
  }

  btnOpenMaterialLib.addEventListener('click', function () { openMaterialLibraryModal(null); });
  matlibClose.addEventListener('click', closeMaterialLibraryModal);
  matlibBtnCloseFooter.addEventListener('click', closeMaterialLibraryModal);
  matlibSearch.addEventListener('input', renderMatlibList);
  matlibFilterBtns.forEach(function (btn) {
    btn.addEventListener('click', function () {
      matlibFilter = btn.dataset.matlibFilter;
      matlibFilterBtns.forEach(function (b) { b.classList.toggle('is-active', b === btn); });
      renderMatlibList();
    });
  });

  matlibBtnNew.addEventListener('click', function () {
    matlibIoNotice.classList.add('is-hidden');
    populateMatlibForm({
      name: '',
      category: 'solid_wood',
      source: '',
      description: '',
      elastic_modulus_mpa: '',
      poisson_ratio: '0.35',
      density_kg_m3: '',
      bending_strength_mpa: '',
      yield_strength_mpa: '',
      ultimate_strength_mpa: '',
      k_def_sc1: 0.60,
      k_def_sc2: 0.80
    }, 'new');
    renderMatlibList();
    matFName.focus();
  });

  matlibBtnDuplicate.addEventListener('click', function () {
    var base = activeMaterialsCatalog.find(function (m) { return m.id === matlibSelectedId; }) || activeMaterialsCatalog[0];
    if (!base) return;
    matlibIoNotice.classList.add('is-hidden');
    populateMatlibForm(Object.assign({}, base, {
      name: base.name + ' (Versi Sendiri)',
      source: base.source || ''
    }), 'new');
    renderMatlibList();
    matFName.focus();
    matFName.select();
  });

  matFCategory.addEventListener('change', function () {
    if (matlibEditMode === 'view') return;
    var d = CATEGORY_DEFAULTS[matFCategory.value];
    if (d) {
      matFCriterion.value = d.crit;
      matFK1.value = String(d.k1);
      matFK2.value = String(d.k2);
    }
    updateMatlibModelBadge(matFCategory.value);
    validateMatlibForm();
  });

  [matFName, matFSource, matFDesc, matFE, matUE, matFNu, matFRho, matURho, matFBend, matUBend, matFYield, matUYield, matFUlt, matUUlt, matFCriterion, matFK1, matFK2].forEach(function (el) {
    el.addEventListener('input', validateMatlibForm);
    el.addEventListener('change', validateMatlibForm);
  });

  matlibBtnCopyPrompt.addEventListener('click', function () {
    var matNameQuery = matFName.value.trim() || '[TULIS NAMA BAHAN DI SINI, mis. Kayu Ulin / Papan PVC 18 mm]';
    var promptText =
      'Berikan data sifat mekanis fisik dari sumber teknis resmi/standar (SNI/EN/ASTM/MatWeb/Wood Database) untuk material: "' + matNameQuery + '".\n' +
      'Jangan mengarang angka. Jika nilainya berupa rentang, ambil nilai rata-rata konservatif dan wajib cantumkan sumber rujukannya.\n' +
      'Jawab HANYA dengan satu blok JSON valid berikut (pakai titik untuk desimal):\n' +
      '{\n' +
      '  "name": "' + matNameQuery + '",\n' +
      '  "category": "solid_wood | engineered_wood | fibreboard | steel | aluminium | brittle_glass_stone | polymer_acrylic",\n' +
      '  "elastic_modulus_mpa": 10000,\n' +
      '  "poisson_ratio": 0.35,\n' +
      '  "density_kg_m3": 680,\n' +
      '  "bending_strength_mpa": 65,\n' +
      '  "yield_strength_mpa": 65,\n' +
      '  "ultimate_strength_mpa": 72,\n' +
      '  "source": "Nama standar / brosur / referensi resmi"\n' +
      '}';

    var okMsg = 'Perintah AI tersalin! Tempel ke AI lalu salin JSON jawabannya ke kotak di bawah.';
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(promptText).then(function () {
        matlibAiCopyStatus.textContent = okMsg;
      }).catch(function () {
        fallbackCopy(promptText);
      });
    } else {
      fallbackCopy(promptText);
    }

    function fallbackCopy(txt) {
      matlibAiPaste.value = txt;
      matlibAiPaste.select();
      try { document.execCommand('copy'); } catch (err) { /* ignore */ }
      matlibAiPaste.value = '';
      matlibAiCopyStatus.textContent = okMsg;
    }
  });

  matlibBtnParseAi.addEventListener('click', function () {
    var raw = (matlibAiPaste.value || '').trim();
    if (!raw) {
      matlibAiParseStatus.textContent = 'Tempel jawaban JSON AI terlebih dahulu.';
      return;
    }
    var cleaned = raw.replace(/```(?:json)?/gi, '').replace(/```/g, '').trim();
    var match = cleaned.match(/\{[\s\S]*\}/);
    if (!match) {
      matlibAiParseStatus.textContent = 'Format JSON { ... } tidak ditemukan di teks tempelan.';
      return;
    }
    try {
      var parsed = JSON.parse(match[0]);
      if (parsed.name) matFName.value = String(parsed.name);
      if (parsed.category && CATEGORY_DEFAULTS[parsed.category]) {
        matFCategory.value = parsed.category;
        updateMatlibModelBadge(parsed.category);
        var def = CATEGORY_DEFAULTS[parsed.category];
        matFCriterion.value = def.crit;
        matFK1.value = String(def.k1);
        matFK2.value = String(def.k2);
      }
      if (parsed.source) matFSource.value = String(parsed.source);
      if (parsed.description) matFDesc.value = String(parsed.description);
      matUE.value = 'MPa';
      matURho.value = 'kgm3';
      matUBend.value = 'MPa';
      matUYield.value = 'MPa';
      matUUlt.value = 'MPa';
      if (parsed.elastic_modulus_mpa != null) matFE.value = String(parsed.elastic_modulus_mpa);
      if (parsed.elastic_modulus_gpa != null && parsed.elastic_modulus_mpa == null) matFE.value = String(Number(parsed.elastic_modulus_gpa) * 1000);
      if (parsed.poisson_ratio != null) matFNu.value = String(parsed.poisson_ratio);
      if (parsed.density_kg_m3 != null) matFRho.value = String(parsed.density_kg_m3);
      if (parsed.bending_strength_mpa != null) matFBend.value = String(parsed.bending_strength_mpa);
      if (parsed.yield_strength_mpa != null) matFYield.value = String(parsed.yield_strength_mpa);
      else if (parsed.bending_strength_mpa != null) matFYield.value = String(parsed.bending_strength_mpa);
      if (parsed.ultimate_strength_mpa != null) matFUlt.value = String(parsed.ultimate_strength_mpa);
      else if (parsed.bending_strength_mpa != null) matFUlt.value = String(parsed.bending_strength_mpa);

      validateMatlibForm();
      matlibAiParseStatus.textContent = 'Data terisi! Periksa angka & cocokkan dengan brosur resmi sebelum menyimpan.';
    } catch (e) {
      matlibAiParseStatus.textContent = 'JSON tidak dapat dibaca: ' + e.message;
    }
  });

  matlibBtnSave.addEventListener('click', function () {
    if (!validateMatlibForm()) return;
    var phys = computeFormPhysics();
    var payload = {
      id: matlibEditMode === 'edit' ? matlibSelectedId : null,
      name: matFName.value.trim(),
      category: matFCategory.value,
      safety_criterion: matFCriterion.value,
      source: matFSource.value.trim(),
      description: matFDesc.value.trim(),
      elastic_modulus_mpa: phys.eMpa,
      poisson_ratio: phys.nu,
      density_kg_m3: phys.rho,
      bending_strength_mpa: phys.bend,
      yield_strength_mpa: phys.yld,
      ultimate_strength_mpa: phys.ult,
      k_def_sc1: phys.k1,
      k_def_sc2: phys.k2,
      apply_after_save: true,
      target_part_id: matlibTargetPartId
    };
    callRuby('save_custom_material', JSON.stringify(payload));
  });

  matlibBtnApply.addEventListener('click', function () {
    var sel = activeMaterialsCatalog.find(function (m) { return m.id === matlibSelectedId; });
    if (!sel) return;
    if (matlibTargetPartId) {
      callRuby('set_part_material', JSON.stringify({ part_id: matlibTargetPartId, material_id: sel.id }));
    } else {
      callRuby('set_material', sel.id);
    }
    closeMaterialLibraryModal();
  });

  matlibBtnDelete.addEventListener('click', function () {
    if (matlibEditMode !== 'edit' || !matlibSelectedId) return;
    callRuby('delete_custom_material', matlibSelectedId);
  });

  matlibBtnImport.addEventListener('click', function () { callRuby('import_material_library'); });
  matlibBtnExport.addEventListener('click', function () { callRuby('export_material_library'); });

  window.StressTestPanel = {
    render: function (data) {
      if (!data || typeof data !== 'object') return;

      renderStudioSection(data.studio, data);

      var studio = data.studio || {};
      var showDims = Boolean(data.ok || hasStudioModel);
      if (hasStudioModel && studio.panjang_mm != null) {
        badge.textContent = (studio.part_name || 'Model') + ' · ' +
          Math.round(studio.panjang_mm) + '×' + Math.round(studio.lebar_mm) + '×' + Math.round(studio.tebal_mm) + ' mm';
        valPanjang.textContent = String(Math.round(studio.panjang_mm));
        valLebar.textContent = String(Math.round(studio.lebar_mm));
        valTebal.textContent = String(Math.round(studio.tebal_mm));
      } else if (data.ok) {
        badge.textContent = data.badge_text || 'Terpilih';
        valPanjang.textContent = data.panjang_text || '0';
        valLebar.textContent = data.lebar_text || '0';
        valTebal.textContent = data.tebal_text || '0';
      } else {
        badge.textContent = data.badge_text || 'Belum Ada Pilihan';
        emptyTitle.textContent = data.title || 'Belum ada objek yang dipilih';
        emptyHint.textContent = data.hint || '';
      }
      badge.parentElement.classList.toggle('is-hidden', !showDims);
      dimCard.classList.toggle('is-hidden', !showDims);
      emptyCard.classList.toggle('is-hidden', showDims);

      renderNamingSection(data);

      var catalog = data.catalog || {};
      var setup = data.setup || {};
      if (Array.isArray(catalog.materials)) activeMaterialsCatalog = catalog.materials;
      if (setup.material_id) activeMaterialId = setup.material_id;
      populateMaterialsGrouped(selMaterial, activeMaterialsCatalog, setup.material_id);

      var activeMat = activeMaterialsCatalog.find(function (m) { return m.id === setup.material_id; });
      if (activeMat) {
        activeMaterialName = activeMat.name;
        materialSpec.textContent =
          (activeMat.group_label || 'Bahan') + ' · Batas ' + formatCleanNumber(activeMat.bending_strength_mpa) +
          ' MPa · ' + formatCleanNumber(activeMat.density_kg_m3) + ' kg/m³';
      }

      renderAssemblyPartsAndJoints(studio, setup);

      if (woodGrainWrap && selGrainDirection) {
        var usesSolidWood = Boolean(activeMat && (activeMat.category === 'solid_wood' || activeMat.category === 'kayu_solid'));
        var stParts = studio && Array.isArray(studio.parts) ? studio.parts : [];
        if (!usesSolidWood && stParts.length > 0) {
          usesSolidWood = stParts.some(function (pt) {
            if (pt.ignored) return false;
            var mid = pt.material_id || setup.material_id;
            var mObj = activeMaterialsCatalog.find(function (m) { return m.id === mid; });
            return Boolean(mObj && (mObj.category === 'solid_wood' || mObj.category === 'kayu_solid'));
          });
        }
        woodGrainWrap.classList.toggle('is-hidden', !usesSolidWood);
        if (typeof setup.grain_direction === 'string' && document.activeElement !== selGrainDirection) {
          selGrainDirection.value = setup.grain_direction;
        }
      }

      var nextUnit = setup.force_unit === 'n' ? 'n' : 'kg';
      activeForceUnit = nextUnit;
      btnUnitKg.classList.toggle('is-active', activeForceUnit === 'kg');
      btnUnitN.classList.toggle('is-active', activeForceUnit === 'n');
      forceUnitBadge.textContent = activeForceUnit === 'kg' ? 'kg' : 'N';
      if (setup.force_n != null) activeForceN = Number(setup.force_n);
      if (setup.force_kg != null) activeForceKg = Number(setup.force_kg);

      var dispText = setup.force_display_text != null ? String(setup.force_display_text) : String(setup.force_text || '');
      if (dispText && document.activeElement !== inpForce) {
        inpForce.value = dispText;
      }

      if (typeof setup.load_direction === 'string') {
        activeLoadDir = setup.load_direction;
        if (document.activeElement !== selLoadDirection) selLoadDirection.value = setup.load_direction;
      }

      renderSolverBanner(data.solver);

      var supportPicks = normalizePicksList(setup.support_pick, setup.support_picks);
      var loadPicks = normalizePicksList(setup.load_pick, setup.load_picks);
      activeSupportPicks = supportPicks;
      activeLoadPicks = loadPicks;
      updateForceDisplayHelper();
      var hasMultiSupport = Array.isArray(setup.support_picks);
      var hasMultiLoad = Array.isArray(setup.load_picks);

      renderMultiPickState(
        supportStatus,
        btnPickSupport,
        supportPicks,
        activePickMode === 'support' || setup.active_pick_mode === 'support',
        'Bidang tumpuan belum ditandai'
      );
      renderMultiPickState(
        loadStatus,
        btnPickLoad,
        loadPicks,
        activePickMode === 'load' || setup.active_pick_mode === 'load',
        'Sisi beban belum ditandai'
      );

      renderPickChips(supportPicksList, hasMultiSupport ? supportPicks : [], 'remove_support_pick', 'tumpuan');
      renderPickChips(loadPicksList, hasMultiLoad ? loadPicks : [], 'remove_load_pick', 'beban', { allowPerPickDirection: true, allowPerPickForce: true });
      updateLoadTotalSummary();
      if (setup.total_force_n != null && loadPicks.length > 0 && loadPicks.every(function (p) { return p.force_n == null; })) {
        activeTotalForceN = Number(setup.total_force_n);
        activeTotalForceKg = setup.total_force_kg != null ? Number(setup.total_force_kg) : (activeTotalForceN / GRAVITY);
      }

      var anyPicks = Boolean(setup.has_picks || supportPicks.length || loadPicks.length);
      btnClearPicks.classList.toggle('is-hidden', !anyPicks);

      if (setup.overlap_warning) {
        overlapNotice.classList.remove('is-hidden');
        overlapNotice.textContent = setup.overlap_warning;
      } else {
        overlapNotice.classList.add('is-hidden');
        overlapNotice.textContent = '';
      }

      if (viewport) {
        viewport.setLoadDirection(activeLoadDir);
        viewport.setPicks(supportPicks, loadPicks);
      }
      renderPickBanner();
      renderAnalysisSection(data.analysis, setup.validation, setup.overlap_warning, setup, showDims);
      if (!matlibModal.classList.contains('is-hidden')) {
        renderMatlibList();
      }
      hideBusyPill();
    },

    onLifetimeUpdated: function (lt) {
      hideBusyPill();
      if (!lt || !activeResultData) return;
      activeResultData.lifetime = lt;
      var pts = getTimelinePoints();
      if (viewport) viewport.setTimelinePoints(pts);
      renderLifetimeSummaryCard();
      if (simMode === 'timeline' && pts.length > 0) {
        simSlider.min = '0';
        simSlider.max = String(pts.length - 1);
        if (timelineIndex >= pts.length) timelineIndex = pts.length - 1;
        applyTimelinePoint(timelineIndex, gpuPlaying);
      }
    },

    onMaterialSaved: function (res) {
      if (!res || typeof res !== 'object') return;
      if (res.ok && res.material) {
        matlibSelectedId = res.material.id;
        matlibIoNotice.className = 'notice-box is-ok';
        matlibIoNotice.textContent = res.message || 'Bahan tersimpan.';
        matlibEditMode = 'edit';
        if (matlibModal && !matlibModal.classList.contains('is-hidden')) {
          closeMaterialLibraryModal();
        }
      } else {
        matlibIoNotice.className = 'notice-box is-err';
        matlibIoNotice.textContent = res.message || 'Gagal menyimpan bahan.';
      }
    },

    onMaterialDeleted: function (res) {
      if (!res || typeof res !== 'object') return;
      matlibIoNotice.className = 'notice-box ' + (res.ok ? 'is-ok' : 'is-err');
      matlibIoNotice.textContent = res.message || '';
      if (res.ok) {
        matlibSelectedId = 'multipleks_20';
        var fallback = activeMaterialsCatalog.find(function (m) { return m.id === 'multipleks_20'; });
        if (fallback) populateMatlibForm(fallback, 'view');
      }
    },

    onMaterialLibraryIO: function (res) {
      if (!res || typeof res !== 'object') return;
      if (res.cancelled) return;
      matlibIoNotice.className = 'notice-box ' + (res.ok ? 'is-ok' : 'is-warn');
      matlibIoNotice.textContent = res.message || '';
    },

    setStep: setActiveStep,
    openMaterialLibrary: openMaterialLibraryModal,
    onImportProgress: handleImportProgress,
    onAnalysisProgress: handleAnalysisProgress,
    showBusy: showBusyPill,
    hideBusy: hideBusyPill,

    updateSimulation: function (overlay) {
      if (!overlay) return;
      if (simMode !== 'load_ramp') return;
      if (viewport && overlay.load_factor != null && !gpuPlaying) {
        viewport.setLoadFactor(overlay.load_factor);
      }
      updatePlayFactorDom(overlay.load_factor != null ? overlay.load_factor : 1.0, Boolean(overlay.playing));
    },

    onVideoExportSession: function (res) { if (uploader) uploader.handleSessionReply(res); },
    onVideoChunkAck: function (res) { if (uploader) uploader.handleChunkAck(res); },
    onVideoFrameAck: function (res) { if (uploader && uploader.handleFrameAck) uploader.handleFrameAck(res); },
    onVideoExportDone: function (res) { if (uploader) uploader.handleDoneReply(res); },

    onReportExportDone: function (res) {
      hideBusyPill();
      if (!res || typeof res !== 'object') return;
      if (res.cancelled) {
        videoNotice.className = 'notice-box is-hidden';
        videoNotice.textContent = '';
        return;
      }
      videoNotice.className = 'notice-box ' + (res.ok ? 'is-ok' : 'is-err');
      videoNotice.textContent = res.message || (res.ok ? 'Laporan berhasil disimpan.' : 'Gagal menyimpan laporan.');
    },

    exportVideo: function (opts) { return startVideoExport(opts); },
    exportReport: function (format) { startReportExport(format); },
    getViewportMetrics: function () { return viewport ? viewport.getMetrics() : { supported: false }; }
  };

  document.addEventListener('DOMContentLoaded', function () {
    callRuby('ready');
  });
})();
