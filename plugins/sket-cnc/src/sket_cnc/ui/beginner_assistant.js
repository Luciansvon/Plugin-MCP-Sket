// Logic helpers for Sket CNC Beginner Mode (strict CSP, zero model/DOM side effects).
(function () {
  'use strict';

  const THICK_BOARD_MM = 28.0;
  const SMALL_PART_MM = 20.0;

  const MATERIAL_PASS_MULT = {
    softwood: 1.0,
    hardwood: 0.75,
    mdf: 1.0,
    acrylic: 0.6,
    plywood_hpl: 0.8
  };

  const MATERIAL_LABELS = {
    softwood: 'Kayu Lunak (Pinus / Sengon)',
    hardwood: 'Kayu Keras (Jati / Mahoni / Sungkai)',
    mdf: 'Papan MDF / HMR / Tripleks',
    plywood_hpl: 'Multipleks + HPL',
    acrylic: 'Akrilik'
  };

  const MACHINE_LABELS = {
    grbl: 'GRBL (.nc)',
    mach3: 'Mach3 (.tap)',
    linuxcnc: 'LinuxCNC (.ngc)'
  };

  const RELIEF_LABELS = {
    none: 'Tanpa coakan sudut',
    dogbone: 'Bentuk tulang (Dogbone)',
    t_bone: 'Bentuk T (T-Bone)'
  };

  const TOOL_TYPE_PLAIN = {
    end_mill: 'Pisau Rata (Up-cut)',
    o_flute: 'O-Flute (Akrilik / Plastik)',
    compression: 'Pisau Kompresi (Rapi Atas-Bawah)',
    down_cut: 'Pisau Down-cut (Atas Rapi)',
    drill: 'Mata Bor Pasak/Lubang'
  };

  function fmt(n, digits) {
    return Number(n || 0).toLocaleString('id-ID', {
      maximumFractionDigits: typeof digits === 'number' ? digits : 3
    });
  }

  function effectiveFluteMm(tool) {
    if (!tool || typeof tool !== 'object') return NaN;
    if (tool.flute_length_mm === undefined) {
      const dia = Number(tool.diameter_mm) || 6.0;
      return Math.min(45.0, Math.max(12.0, dia * 3.5));
    }
    if (tool.flute_length_mm === null || tool.flute_length_mm === '') return NaN;
    return Number(tool.flute_length_mm);
  }

  // Exact parity with validation.rs / phase2_cam25d.rs::valid_cutting_tool.
  function isValidCuttingTool(tool) {
    if (!tool || typeof tool !== 'object') return false;
    if (tool.catalog_only === true || tool.cam_supported === false) return false;
    if (!['end_mill', 'down_cut', 'compression', 'o_flute'].includes(tool.tool_type)) return false;
    const dia = Number(tool.diameter_mm);
    const flute = effectiveFluteMm(tool);
    const passD = Number(tool.pass_depth_mm);
    const feed = Number(tool.feed_rate_mm_min);
    const plunge = Number(tool.plunge_rate_mm_min);
    const rpm = Number(tool.spindle_rpm);
    return Number.isFinite(dia) && dia > 0
      && Number.isFinite(flute) && flute > 0
      && Number.isFinite(passD) && passD > 0
      && Number.isFinite(feed) && feed > 0
      && Number.isFinite(plunge) && plunge > 0
      && Number.isFinite(rpm) && rpm > 0;
  }

  // Exact parity with phase2_cam25d.rs::compression_hpl_entry.
  function compressionHplEntry(tool, material) {
    if (material !== 'plywood_hpl' || !tool || tool.tool_type !== 'compression') return null;
    const explicit = Number(tool.upcut_length_mm);
    if (tool.upcut_length_mm !== undefined && tool.upcut_length_mm !== null && Number.isFinite(explicit) && explicit > 0) {
      return explicit;
    }
    const byId = { comp_4: 4.0, comp_6: 5.5, comp_6_lr: 5.5, comp_8: 7.0, comp_10: 8.0, comp_12: 9.0 };
    return Object.prototype.hasOwnProperty.call(byId, tool.id) ? byId[tool.id] : null;
  }

  function checkToolEligibility(tool, opts) {
    const material = (opts && opts.material) || 'softwood';
    const requiredDepthMm = Number((opts && opts.requiredDepthMm) || 0);
    const minPocketDepthMm = opts && opts.minPocketDepthMm !== undefined ? opts.minPocketDepthMm : null;
    const rawMinThickness = opts && opts.minThicknessMm;
    const minThicknessMm = rawMinThickness !== undefined && rawMinThickness !== null
      && Number.isFinite(Number(rawMinThickness)) && Number(rawMinThickness) > 0
      ? Number(rawMinThickness)
      : null;
    if (!isValidCuttingTool(tool)) {
      return { ok: false, reason: 'Jenis atau parameter pisau ini belum didukung CAM 2.5D.' };
    }
    const dia = Number(tool.diameter_mm);
    const flute = effectiveFluteMm(tool);
    if (requiredDepthMm > flute + 1e-6) {
      return {
        ok: false,
        reason: `Bagian tajam (${fmt(flute, 1)} mm) lebih pendek dari kebutuhan potong (${fmt(requiredDepthMm, 1)} mm).`
      };
    }
    const mult = MATERIAL_PASS_MULT[material];
    if (typeof mult !== 'number') {
      return { ok: false, reason: 'Jenis bahan tidak dikenal.' };
    }
    const passD = Number(tool.pass_depth_mm);
    let effPass = passD * mult;
    const maxPass = Math.min(dia * 1.5, flute);
    if (effPass > maxPass + 1e-6) {
      return { ok: false, reason: 'Kikisan per lapis melebihi batas aman 1,5 kali diameter pisau.' };
    }
    if (material === 'plywood_hpl' && tool.tool_type === 'compression') {
      const entry = compressionHplEntry(tool, material);
      if (entry === null) {
        return {
          ok: false,
          reason: 'Syarat kedalaman masuk lapisan HPL untuk pisau kompresi ini belum terverifikasi.'
        };
      }
      if (passD + 1e-6 >= entry) {
        effPass = Math.min(passD, Math.max(effPass, entry));
      }
      if (effPass + 1e-6 < entry) {
        return {
          ok: false,
          reason: `Kikisan efektif (${fmt(effPass, 1)} mm) di bawah syarat masuk HPL (${fmt(entry, 1)} mm).`
        };
      }
      if (minThicknessMm !== null && minThicknessMm + 1e-6 < entry) {
        return {
          ok: false,
          reason: `Ada papan tipis (${fmt(minThicknessMm, 1)} mm) di bawah zona masuk kompresi (${fmt(entry, 1)} mm).`
        };
      }
      if (minPocketDepthMm !== null && minPocketDepthMm + 1e-6 < entry) {
        return {
          ok: false,
          reason: `Ada kantong dangkal (${fmt(minPocketDepthMm, 1)} mm) di bawah zona masuk kompresi (${fmt(entry, 1)} mm).`
        };
      }
    }
    return { ok: true, effPass, flute };
  }

  function ringMinSpan(points) {
    if (!Array.isArray(points) || points.length < 3) return null;
    let minX = Infinity;
    let maxX = -Infinity;
    let minY = Infinity;
    let maxY = -Infinity;
    points.forEach((pt) => {
      if (!Array.isArray(pt) || pt.length < 2) return;
      const x = Number(pt[0]);
      const y = Number(pt[1]);
      if (!Number.isFinite(x) || !Number.isFinite(y)) return;
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    });
    if (!Number.isFinite(minX) || !Number.isFinite(minY)) return null;
    const w = maxX - minX;
    const h = maxY - minY;
    const span = Math.min(w, h);
    return span > 0.1 ? span : null;
  }

  function analyzeBoards(parts) {
    const list = Array.isArray(parts) ? parts : [];
    const bucketMap = new Map();
    const drillMap = new Map();
    const thickParts = [];
    const standardParts = [];
    const smallParts = [];
    let maxThicknessMm = 0;
    let minThicknessMm = Infinity;
    let totalQty = 0;
    let hasBottomFeatures = false;
    let has3dSurface = false;
    let minHoleSpanMm = null;
    let minPocketDepthMm = null;

    list.forEach((p) => {
      if (!p) return;
      const th = Number(p.thickness_mm) || 0;
      const w = Number(p.width_mm) || 0;
      const h = Number(p.height_mm) || 0;
      const qty = Math.max(1, Math.round(Number(p.qty ?? 1) || 1));
      totalQty += qty;
      if (th > maxThicknessMm) maxThicknessMm = th;
      if (th > 0 && th < minThicknessMm) minThicknessMm = th;

      const key = th.toFixed(2);
      if (!bucketMap.has(key)) {
        bucketMap.set(key, {
          thicknessMm: th,
          label: `${fmt(th)} mm`,
          boardCount: 0,
          totalQty: 0,
          names: []
        });
      }
      const bucket = bucketMap.get(key);
      bucket.boardCount += 1;
      bucket.totalQty += qty;
      if (!bucket.names.includes(p.name)) bucket.names.push(p.name);

      if (th > THICK_BOARD_MM) thickParts.push(p);
      else standardParts.push(p);

      // Only flag tiny hardware/insert candidates (max dimension <= 20 mm) as advisory.
      if (Math.max(w, h, th) > 0 && Math.max(w, h, th) <= SMALL_PART_MM) {
        smallParts.push({
          id: p.id,
          name: p.name,
          sizeLabel: `${fmt(w, 1)} × ${fmt(h, 1)} × ${fmt(th, 1)} mm`
        });
      }

      if (p.side === 'bottom') hasBottomFeatures = true;
      (Array.isArray(p.pockets) ? p.pockets : []).forEach((pk) => {
        if (pk && pk.side === 'bottom') hasBottomFeatures = true;
        const d = Number(pk && pk.depth_mm);
        if (Number.isFinite(d) && d > 0) {
          const effD = th > 0 ? Math.min(d, th) : d;
          if (minPocketDepthMm === null || effD < minPocketDepthMm) minPocketDepthMm = effD;
        }
        const span = ringMinSpan(pk && pk.points);
        if (span !== null && (minHoleSpanMm === null || span < minHoleSpanMm)) minHoleSpanMm = span;
      });
      (Array.isArray(p.drills) ? p.drills : []).forEach((dr) => {
        if (!dr) return;
        const side = dr.side === 'bottom' ? 'bottom' : 'top';
        if (side === 'bottom') hasBottomFeatures = true;
        const dia = Number(dr.diameter_mm);
        if (!Number.isFinite(dia) || dia <= 0) return;
        const key = dia.toFixed(3);
        if (!drillMap.has(key)) drillMap.set(key, { diameterMm: dia, depthMm: 0, sides: new Set() });
        const entry = drillMap.get(key);
        const depth = Number(dr.depth_mm);
        if (Number.isFinite(depth) && depth > entry.depthMm) entry.depthMm = depth;
        entry.sides.add(side);
      });
      (Array.isArray(p.through_holes) ? p.through_holes : []).forEach((ring) => {
        const span = ringMinSpan(ring);
        if (span !== null && (minHoleSpanMm === null || span < minHoleSpanMm)) minHoleSpanMm = span;
      });
      if (p.has_3d_surface || (Array.isArray(p.surface_triangles) && p.surface_triangles.length > 0)) {
        has3dSurface = true;
      }
    });

    const buckets = Array.from(bucketMap.values()).sort((a, b) => b.thicknessMm - a.thicknessMm);
    const drillNeeds = Array.from(drillMap.values())
      .map((d) => ({ diameterMm: d.diameterMm, depthMm: d.depthMm, sides: Array.from(d.sides).sort() }))
      .sort((a, b) => a.diameterMm - b.diameterMm);
    return {
      partCount: list.length,
      totalQty,
      buckets,
      maxThicknessMm,
      minThicknessMm: Number.isFinite(minThicknessMm) ? minThicknessMm : 0,
      thickParts,
      standardParts,
      smallParts,
      hasMixedThick: thickParts.length > 0 && standardParts.length > 0,
      hasBottomFeatures,
      has3dSurface,
      drillNeeds,
      minHoleSpanMm,
      minPocketDepthMm
    };
  }

  function scoreCandidate(entry, analysis, material) {
    const t = entry.tool;
    const dia = Number(t.diameter_mm);
    const shank = Number(t.shank_diameter_mm || dia || 6);
    let score = 0;

    if (analysis.maxThicknessMm > THICK_BOARD_MM) {
      if (dia >= 12) score += 35;
      else if (dia >= 10) score += 28;
      else score += 15;
    } else if (dia >= 5.5 && dia <= 6.5) {
      score += 36;
    } else if (dia >= 7.5 && dia <= 8.5) {
      score += 30;
    } else if (dia >= 3.5 && dia <= 4.5) {
      score += 12;
    } else if (dia >= 9.5) {
      score += 8;
    } else {
      score += 5;
    }

    if (material === 'mdf') {
      if (t.tool_type === 'compression') score += 25;
      else if (t.tool_type === 'down_cut') score += 18;
      else score += 16;
    } else if (material === 'plywood_hpl') {
      if (t.tool_type === 'compression') score += 28;
      else if (t.tool_type === 'down_cut') score += 24;
      else score += 18;
    } else if (material === 'acrylic') {
      if (tool_is_oflute(t)) score += 26;
      else if (t.tool_type === 'end_mill') score += 18;
      else score += 12;
    } else {
      if (t.tool_type === 'end_mill') score += 22;
      else if (t.tool_type === 'compression') score += 16;
      else score += 14;
    }

    if (entry.source === 'library') score += 8;
    if (shank >= 10 && analysis.maxThicknessMm <= THICK_BOARD_MM) score -= 25;
    if (analysis.minHoleSpanMm !== null && dia > analysis.minHoleSpanMm - 0.1) score -= 40;
    return score;
  }

  function describeToolOption(entry, index, analysis, check) {
    const t = entry.tool;
    const dia = Number(t.diameter_mm);
    const shank = Number(t.shank_diameter_mm || dia || 6);
    const roleLabel = index === 0 ? 'Utama' : `Cadangan ${index}`;
    const sourceBadge = entry.source === 'library' ? 'Pustaka aktif' : 'Kandidat katalog';
    const notes = [];
    if (index === 0) {
      notes.push(t.tool_type === 'compression'
        ? 'Hasil tepi atas dan bawah lebih rapi.'
        : 'Paling seimbang antara kecepatan dan kerapian sudut.');
    } else if (dia >= 8) {
      notes.push('Lebih kokoh dan mudah ditemukan di kebanyakan bengkel PT.');
    } else {
      notes.push('Alternatif cadangan jika pisau utama sedang kosong di PT.');
    }
    let shankNote = '';
    if (shank >= 10) {
      shankNote = `Gagang besar Ø${fmt(shank, 1)} mm, pastikan penjepit mesin PT muat.`;
    }
    let holeNote = '';
    if (analysis.minHoleSpanMm !== null && dia > analysis.minHoleSpanMm - 0.1) {
      holeNote = `Peringatan ukuran: diameter ${fmt(dia, 1)} mm bisa terlalu besar untuk celah/lubang ±${fmt(analysis.minHoleSpanMm, 1)} mm.`;
    }
    const catalogNote = entry.source === 'catalog'
      ? 'Parameter katalog: konfirmasi ke operator PT sebelum potong.'
      : '';
    return {
      id: t.id,
      tool: t,
      source: entry.source,
      roleLabel,
      sourceBadge,
      typeLabel: TOOL_TYPE_PLAIN[t.tool_type] || t.tool_type,
      fluteMm: check.flute,
      shankMm: shank,
      effPassMm: check.effPass,
      summaryLine: `Ø${fmt(dia, 1)} mm · Panjang tajam ${fmt(check.flute, 0)} mm · Gagang ${fmt(shank, 1)} mm`,
      reason: notes.join(' '),
      shankNote,
      holeNote,
      catalogNote
    };
  }

  function pickDiverseTop3(scoredEntries) {
    if (scoredEntries.length <= 3) return scoredEntries;
    const chosen = [];
    const seenDia = new Set();
    const seenType = new Set();
    const remaining = scoredEntries.slice();

    // Pick best overall first.
    const first = remaining.shift();
    chosen.push(first);
    seenDia.add(Math.round(Number(first.tool.diameter_mm) * 2));
    seenType.add(first.tool.tool_type);

    // Pick next 2 prioritizing unseen diameter/type ONLY when score is competitive,
    // so heavy 12 mm shank tools never displace standard 8 mm bits on thin boards.
    while (chosen.length < 3 && remaining.length > 0) {
      const floorScore = remaining[0].score - 18;
      let idx = remaining.findIndex((e) => e.score >= floorScore && !seenDia.has(Math.round(Number(e.tool.diameter_mm) * 2)));
      if (idx < 0) idx = remaining.findIndex((e) => e.score >= floorScore && !seenType.has(e.tool.tool_type));
      if (idx < 0) idx = 0;
      const picked = remaining.splice(idx, 1)[0];
      chosen.push(picked);
      seenDia.add(Math.round(Number(picked.tool.diameter_mm) * 2));
      seenType.add(picked.tool.tool_type);
    }
    return chosen;
  }

  function materialGuidance(material) {
    switch (material) {
      case 'plywood_hpl':
        return 'Untuk Multipleks + HPL, hanya pisau yang lolos syarat ketebalan dan pengali bahan HPL (80%) yang ditampilkan agar lapisan HPL tidak mengelupas atau gagal dihitung.';
      case 'acrylic':
        return 'Untuk Akrilik, gunakan pisau yang bersih buang serpihan dan minta operator PT cek putaran mesin agar pinggiran tidak meleleh.';
      case 'hardwood':
        return 'Untuk Kayu Keras, aplikasi otomatis menipiskan kikisan per lapis agar mata pisau lebih awet dan tidak membakar kayu.';
      case 'mdf':
        return 'Untuk MDF, HMR, atau Tripleks, pisau dengan panjang bilah lebih besar dari tebal papan paling aman dan bersih.';
      default:
        return 'Untuk Kayu Lunak, pilih pisau sesuai ketebalan papan; siapkan 1–2 cadangan untuk operator PT.';
    }
  }

  function tool_is_oflute(t) {
    return t && (t.tool_type === 'o_flute' || Number(t.flutes) === 1 || /o-?flute/i.test(String(t.name)));
  }

  const HELIX_TOOL_TYPES = ['end_mill', 'down_cut', 'compression', 'o_flute'];

  // A drill hole is solvable by a matching precision bit/Forstner or a smaller helical endmill with enough flute.
  function hasDrillSolution(tool, need) {
    if (!tool || tool.catalog_only === true || tool.cam_supported === false) return false;
    const dia = Number(tool.diameter_mm);
    if (!Number.isFinite(dia) || dia <= 0) return false;
    const flute = effectiveFluteMm(tool);
    if (!Number.isFinite(flute) || flute + 1e-6 < Number(need.depthMm || 0)) return false;
    const precision = (tool.tool_type === 'drill' || tool.tool_type === 'forstner')
      && Math.abs(dia - Number(need.diameterMm)) <= 0.05 + 1e-9;
    const helical = HELIX_TOOL_TYPES.includes(tool.tool_type) && dia <= Number(need.diameterMm) - 0.6 + 1e-9;
    return precision || helical;
  }

  function drillWarningText(needs) {
    if (!needs.length) return '';
    const details = needs.map((d) => {
      const helixMax = Math.max(0.5, Number(d.diameterMm) - 0.6);
      return `Ø${fmt(d.diameterMm, 2)} mm sedalam ${fmt(d.depthMm, 1)} mm (sisi ${d.sides.join(', ')}): tidak ada mata bor presisi/Forstner dalam toleransi 0,05 mm, dan tidak ada endmill heliks Ø${fmt(helixMax, 2)} mm atau lebih kecil yang cukup panjang`;
    });
    return 'Lubang bor berikut belum punya solusi: ' + details.join('; ') + '. Siapkan mata bor atau endmill yang sesuai di pustaka aktif atau katalog, lalu hitung ulang.';
  }

  function recommendTools(opts) {
    const parts = (opts && opts.parts) || [];
    const material = (opts && opts.material) || 'softwood';
    const tools = Array.isArray(opts && opts.tools) ? opts.tools : [];
    const catalog = Array.isArray(opts && opts.catalog) ? opts.catalog : [];
    const overcutMm = Number.isFinite(Number(opts && opts.overcutMm)) ? Math.max(0, Number(opts.overcutMm)) : 0.3;
    const doubleSided = Boolean(opts && opts.doubleSided);
    const rawPinDia = Number(opts && opts.pinDiaMm);
    const pinDiaMm = Number.isFinite(rawPinDia) && rawPinDia > 0 ? rawPinDia : 6.0;

    const analysis = analyzeBoards(parts);
    const baseDepth = analysis.maxThicknessMm > 0 ? analysis.maxThicknessMm : 18.0;
    const requiredDepthMm = baseDepth + overcutMm;

    const merged = [];
    const seenIds = new Set();
    tools.forEach((t) => {
      if (!t || !t.id || seenIds.has(t.id)) return;
      seenIds.add(t.id);
      merged.push({ tool: t, source: 'library' });
    });
    catalog.forEach((t) => {
      if (!t || !t.id || seenIds.has(t.id)) return;
      seenIds.add(t.id);
      merged.push({ tool: t, source: 'catalog' });
    });

    const drillNeeds = Array.isArray(analysis.drillNeeds) ? analysis.drillNeeds : [];
    const unsupportedDrills = drillNeeds
      .filter((need) => !merged.some((entry) => hasDrillSolution(entry.tool, need)))
      .map((need) => ({ diameterMm: need.diameterMm, depthMm: need.depthMm, sides: need.sides.slice() }));
    const drillWarning = drillWarningText(unsupportedDrills);

    const eligible = [];
    merged.forEach((entry) => {
      const check = checkToolEligibility(entry.tool, {
        material,
        requiredDepthMm,
        minPocketDepthMm: analysis.minPocketDepthMm,
        minThicknessMm: analysis.minThicknessMm
      });
      if (!check.ok) return;
      eligible.push({
        entry,
        check,
        score: scoreCandidate(entry, analysis, material)
      });
    });

    eligible.sort((a, b) => b.score - a.score);
    const topEntries = pickDiverseTop3(eligible.map((item) => ({
      ...item.entry,
      check: item.check,
      score: item.score
    })));

    const options = topEntries.map((item, idx) => describeToolOption(item, idx, analysis, item.check));

    let pinDrills = [];
    if (doubleSided || analysis.hasBottomFeatures) {
      const needPinDepth = baseDepth + 2.0;
      pinDrills = merged
        .filter((e) => e.tool.tool_type === 'drill'
          && e.tool.catalog_only !== true
          && e.tool.cam_supported !== false
          && Math.abs(Number(e.tool.diameter_mm) - pinDiaMm) <= 0.05 + 1e-9
          && effectiveFluteMm(e.tool) + 1e-6 >= needPinDepth)
        .map((e) => ({
          id: e.tool.id,
          name: e.tool.name,
          diameterMm: Number(e.tool.diameter_mm),
          fluteMm: effectiveFluteMm(e.tool),
          source: e.source
        }))
        .sort((a, b) => Math.abs(a.diameterMm - pinDiaMm) - Math.abs(b.diameterMm - pinDiaMm))
        .slice(0, 3);
    }

    return {
      analysis,
      requiredDepthMm,
      materialNote: materialGuidance(material),
      options,
      pinDrills,
      drillNeeds,
      unsupportedDrills,
      drillWarning
    };
  }

  function translateSafetyCheck(check) {
    const code = String((check && check.code) || '');
    const rawMessage = String((check && check.message) || code || 'Perlu diperiksa.');
    const table = {
      profile_flute_reach_insufficient: {
        title: 'Mata pisau terlalu pendek untuk ketebalan papan ini',
        explanation: 'Ada papan yang lebih tebal daripada bagian tajam pisau utama sehingga batang atas atau penjepit pisau bisa menabrak kayu.',
        actionHint: 'Pilih pisau yang lebih panjang di Langkah 2, atau pisahkan papan tebal (>28 mm) di Langkah 1.'
      },
      pin_tool_unavailable: {
        title: 'Belum ada mata bor pasak yang cukup panjang',
        explanation: 'Pemotongan dua sisi butuh lubang pasak tembus sebagai patokan balik papan, namun belum ada mata bor dengan ukuran & panjang yang pas.',
        actionHint: 'Pastikan desain memang butuh potong 2 sisi, atau tambahkan mata bor yang cukup panjang untuk PT di pustaka.'
      },
      two_sided_required: {
        title: 'Ada pengerjaan di sisi bawah papan',
        explanation: 'Ditemukan coakan atau lubang pada bagian bawah papan sehingga kayu perlu dibalik selama pemotongan.',
        actionHint: 'Aktifkan mode potong dua sisi hanya jika coakan bawah itu benar-benar disengaja.'
      },
      profile_path_unavailable: {
        title: 'Penahan papan (tab) tidak muat di papan kecil',
        explanation: 'Ada papan berukuran kecil sehingga jumlah jembatan penahan standar tidak cukup untuk tepinya.',
        actionHint: 'Aman disesuaikan khusus untuk papan kecil tersebut lewat pilihan di atas.'
      },
      hole_smaller_than_bit: {
        title: 'Diameter pisau lebih besar dari lubang di gambar',
        explanation: 'Pisau yang dipilih terlalu lebar untuk masuk ke lubang tembus pada papan.',
        actionHint: 'Ganti pisau lebih kecil (misalnya 6 mm atau 3 mm) jika tersedia, atau ubah ukuran lubang di SketchUp.'
      },
      hole_path_unavailable: {
        title: 'Jalur lubang tembus tidak dapat dibentuk dengan pisau ini',
        explanation: 'Bentuk atau sudut sempit lubang terlalu kecil untuk dilewati diameter pisau saat ini.',
        actionHint: 'Periksa papan yang ditandai atau gunakan pisau berdiameter lebih kecil.'
      },
      opposing_blind_cuts: {
        title: 'Coakan dari atas dan bawah saling menembus',
        explanation: 'Kedalaman coakan atas ditambah coakan bawah melebihi ketebalan papan.',
        actionHint: 'Periksa kembali desain di SketchUp atau isi kedalaman kerja yang menyisakan ketebalan kayu.'
      },
      compression_entry_exceeds_user_limit: {
        title: 'Pisau kompresi tidak cocok dengan batas kikis bahan HPL',
        explanation: 'Pisau kompresi perlu langsung masuk melewati lapisan HPL agar pinggirnya tidak pecah, sedangkan setelan saat ini lebih tipis.',
        actionHint: 'Kembali ke Langkah 2 lalu pilih pisau rata atau down-cut yang disarankan aplikasi.'
      },
      compression_entry_unknown: {
        title: 'Kedalaman masuk pisau kompresi ini untuk HPL belum terverifikasi',
        explanation: 'Untuk melindungi lapisan HPL dari gompal, pisau kompresi katalog perlu data kedalaman masuk dari produsen.',
        actionHint: 'Pilih pisau rata/down-cut dari daftar Langkah 2, atau minta operator PT memverifikasinya.'
      },
      compression_entry_too_shallow: {
        title: 'Papan atau kantong terlalu dangkal untuk pisau kompresi HPL',
        explanation: 'Pisau kompresi membutuhkan kedalaman masuk melewati panjang bilah up-cut agar lapisan atas HPL tidak gompal, sedangkan papan atau kantong ini lebih dangkal.',
        actionHint: 'Gunakan pisau down-cut atau pisau rata di Langkah 2, atau perdalam kantong melewati zona masuk pisau kompresi.'
      },
      S3D_GRID_BUDGET: {
        title: 'Resolusi ukiran 3D terlalu padat dan melewati batas hitungan',
        explanation: 'Kombinasi ukuran bidang 3D dan jarak geser perapian yang terlalu rapat menghasilkan titik grid melebihi batas kerja sistem.',
        actionHint: 'Perbesar jarak geser perapian akhir (%) di tab Lanjutan & 3D, atau gunakan pisau perapian berdiameter lebih besar.'
      },
      chamfer_severs_tabs: {
        title: 'Talang tepi miring memotong habis jembatan penahan (tab)',
        explanation: 'Lebar atau kedalaman talang tepi menembus ke zona jembatan penahan sehingga kepingan papan berisiko terlepas saat dipotong.',
        actionHint: 'Kurangi lebar talang tepi, tambah tinggi jembatan penahan, atau matikan talang tepi pada pemotongan dua sisi.'
      },
      pocket_partial_unreachable: {
        title: 'Sebagian area kantong terlalu sempit untuk diameter pisau',
        explanation: 'Ada sudut atau celah sempit di dalam kantong yang tidak dapat dimasuki oleh pisau pilihan saat ini sehingga sebagian bahan tersisa.',
        actionHint: 'Gunakan mata pisau berdiameter lebih kecil atau lebarkan celah kantong di model SketchUp.'
      },
      air_cut_below_surface_3d: {
        title: 'Operasi lanjutan memotong di udara di bawah permukaan ukiran 3D',
        explanation: 'Jalur ukir V atau talang tepi berada pada area yang sudah dikikis lebih dalam oleh permukaan 3D sehingga pisau berisiko bergerak di udara atau menabrak tepi.',
        actionHint: 'Periksa batas ukiran 3D dan area ukir V/talang di model, atau pisahkan pengerjaannya.'
      },
      low_chipload: {
        title: 'Kikisan per gigi (chipload) terlalu tipis, pisau berisiko menggesek panas',
        explanation: 'Kecepatan gerak terlalu lambat dibanding putaran spindel sehingga pisau hanya menggesek bahan dan menimbulkan panas berlebih atau gosong.',
        actionHint: 'Naikkan kecepatan gerak (feed rate) atau turunkan putaran spindel (RPM) di pustaka mata pisau.'
      },
      unsafe_tool_cut_parameters: {
        title: 'Parameter kecepatan atau putaran mata pisau tidak aman',
        explanation: 'Kombinasi diameter pisau, kecepatan gerak, atau putaran spindel (RPM) melampaui batas aman fisik mesin dan mata pisau.',
        actionHint: 'Sesuaikan RPM, kecepatan gerak, atau diameter pisau di tab Pisau sesuai spesifikasi produsen alat.'
      },
      chamfer_exceeds_part_width: {
        title: 'Lebar talang tepi melebihi lebar bagian papan yang sempit',
        explanation: 'Lebar talang tepi terlalu besar untuk bagian papan yang ramping sehingga berisiko mengikis habis permukaan atas papan.',
        actionHint: 'Perkecil lebar talang tepi agar menyisakan bidang atas yang cukup pada seluruh papan.'
      },
      empty_operation: {
        title: 'Ada operasi yang tidak menghasilkan jalur potong',
        explanation: 'Salah satu operasi aktif (misalnya ukiran 3D atau bentuk tertentu) tidak menemukan bidang kerja untuk dipotong.',
        actionHint: 'Periksa apakah operasi lanjutan memang dibutuhkan untuk papan yang dipilih.'
      },
      deep_pass: {
        title: 'Kikisan per lapis terlalu tebal untuk ukuran pisau',
        explanation: 'Setelan sekali turun melebihi 1,5 kali diameter pisau dan berisiko mematahkan mata pisau.',
        actionHint: 'Pilih pisau lain yang disarankan di Langkah 2 atau kecilkan kikisan per lapis.'
      },
      no_tabs: {
        title: 'Pemotongan tanpa jembatan penahan (tab)',
        explanation: 'Kepingan papan berisiko bergeser atau terlempar ketika potongan hampir putus.',
        actionHint: 'Pastikan meja vakum/klem PT cukup kuat menahan seluruh kepingan kecil.'
      },
      drill_tool_unavailable: {
        title: 'Ukuran lubang bor tidak cocok dengan pisau/bor aktif',
        explanation: 'Tidak ditemukan mata bor dengan ukuran tepat maupun pisau lebih kecil untuk bor melingkar.',
        actionHint: 'Cek ukuran lubang bor di model atau lengkapi ukuran bor bersama operator PT.'
      },
      drill_flute_too_short: {
        title: 'Mata pisau/bor kurang panjang untuk kedalaman lubang',
        explanation: 'Kedalaman lubang melebihi panjang bagian tajam alat yang tersedia.',
        actionHint: 'Gunakan alat yang lebih panjang atau kurangi kedalaman lubang.'
      }
    };
    const found = table[code];
    if (found) {
      return { code, ...found, rawMessage };
    }
    return {
      code,
      title: 'Pemeriksaan teknis jalur potong',
      explanation: rawMessage,
      actionHint: 'Perlihatkan bagian Detail Teknis kepada operator PT jika belum jelas.',
      rawMessage
    };
  }

  function buildOperatorSummary(ctx) {
    const modelName = ctx.modelTitle || 'Tanpa judul';
    const matLabel = MATERIAL_LABELS[ctx.material] || ctx.material || 'Belum dipilih';
    const machLabel = MACHINE_LABELS[ctx.machine] || 'GRBL (.nc)';
    const analysis = ctx.analysis || analyzeBoards(ctx.parts || []);

    let statusLabel = 'TAHAP KOORDINASI AWAL (Belum Dihitung Ulang)';
    if (ctx.camEligible && !ctx.blocked) {
      statusLabel = 'SIAP DISIMPAN (Kode Mesin Sudah Terhitung)';
    } else if (ctx.blocked) {
      statusLabel = 'PERLU PERBAIKAN (EKSPOR DITAHAN)';
    } else if (ctx.hadCamBefore || ctx.dirtyAfterChange) {
      statusLabel = 'PERLU HITUNG ULANG (Ada Perubahan Pisau/Mesin/Setelan)';
    } else if (ctx.nestEligible) {
      statusLabel = 'TAHAP KOORDINASI AWAL (Tata Letak & DXF Siap, Kode Mesin Belum Dihitung)';
    }

    const lines = [
      '=== RINGKASAN KOORDINASI CNC UNTUK OPERATOR PT ===',
      `Model: ${modelName}`,
      `Status: ${statusLabel}`,
      ''
    ];

    lines.push('1. BAHAN & DAFTAR PAPAN');
    lines.push(`- Bahan rencana: ${matLabel}`);
    if (!analysis.partCount) {
      lines.push('- Papan: belum ada papan yang dipindai.');
    } else {
      const thickDesc = analysis.buckets.map((b) => `${b.label} (${b.totalQty} keping)`).join(', ');
      lines.push(`- Total papan aktif: ${analysis.totalQty} keping (${analysis.partCount} komponen)`);
      lines.push(`- Ketebalan: ${thickDesc}`);
      if (ctx.sheetCount > 0) {
        lines.push(`- Perkiraan lembaran (${fmt(ctx.sheetW, 0)}×${fmt(ctx.sheetH, 0)} mm): ${ctx.sheetCount} lembar`);
      }
      if (ctx.partialText) lines.push(`- Catatan pemisahan: ${ctx.partialText}`);
      if (analysis.smallParts.length) {
        const smallList = analysis.smallParts.map((s) => `${s.name} (${s.sizeLabel})`).join(', ');
        lines.push(`- Objek sangat kecil (cek apakah baut/aksesoris): ${smallList}`);
      }
    }
    lines.push('');

    lines.push('2. PILIHAN MATA PISAU (UTAMA + CADANGAN)');
    const primary = ctx.selectedTool;
    if (primary) {
      const prefix = primary.number ? `T${primary.number} ` : '';
      const srcNote = ctx.unsavedCatalogIds && ctx.unsavedCatalogIds.includes(primary.id)
        ? 'Kandidat katalog (belum disimpan ke model; konfirmasi stok ke operator PT)'
        : (primary.settings_status === 'unverified_candidate'
          ? 'Kandidat katalog (konfirmasi parameter di mesin PT)'
          : 'Dari pustaka aktif');
      lines.push(`- Pisau utama dipilih: ${prefix}${primary.name} · Ø${fmt(primary.diameter_mm, 1)} mm · panjang tajam ${fmt(effectiveFluteMm(primary), 0)} mm · gagang ${fmt(primary.shank_diameter_mm || primary.diameter_mm, 1)} mm [${srcNote}]`);
    } else {
      lines.push('- Pisau utama dipilih: belum dipilih.');
    }

    const backups = (ctx.options || []).filter((o) => !primary || o.id !== primary.id);
    if (backups.length) {
      lines.push('- Opsi pisau cadangan (jika stok utama PT tidak ada):');
      backups.forEach((b, idx) => {
        lines.push(`  • Cadangan ${idx + 1}: ${b.tool.name} (${b.summaryLine}) [${b.sourceBadge}]`);
      });
    } else {
      lines.push('- Opsi pisau cadangan: belum ada alternatif lain yang memenuhi panjang potong papan ini.');
    }

    const reliefName = RELIEF_LABELS[ctx.reliefMode] || ctx.reliefMode || 'Dogbone';
    lines.push(`- Coakan sudut dalam: ${reliefName}${ctx.reliefMode === 'none' ? '' : ` (diameter ${fmt(ctx.reliefDiaMm, 1)} mm)`}`);
    if (ctx.drillWarning) {
      lines.push(`- Kebutuhan mata bor: ${ctx.drillWarning}`);
    }
    lines.push('');

    lines.push('3. PENGERJAAN & MESIN PT');
    if (ctx.doubleSided) {
      const axisText = ctx.flipAxis === 'y' ? 'balik atas-bawah (sumbu Y)' : 'balik kiri-kanan (sumbu X)';
      lines.push(`- Sisi potong: DUA SISI (${axisText}, pasak posisi Ø${fmt(ctx.pinDiaMm, 1)} mm)`);
      if (ctx.pinDrills && ctx.pinDrills.length) {
        lines.push(`- Mata bor pasak yang cocok: ${ctx.pinDrills.map((d) => `${d.name} (Ø${fmt(d.diameterMm, 1)} mm, jangkauan ${fmt(d.fluteMm, 0)} mm)`).join('; ')}`);
      } else {
        lines.push(`- Peringatan bor pasak: belum ada mata bor Ø${fmt(ctx.pinDiaMm || 6, 1)} mm yang cukup panjang di pustaka atau katalog.`);
      }
    } else {
      lines.push('- Sisi potong: SATU SISI (dari permukaan atas)');
    }
    lines.push(`- Pengendali mesin tujuan: ${machLabel}`);
    lines.push('- Titik nol benda kerja: Disetel oleh operator PT di koordinat G54 (permukaan bahan/meja).');
    if (ctx.camEligible && !ctx.blocked && Array.isArray(ctx.gcodeFiles) && ctx.gcodeFiles.length) {
      lines.push(`- Berkas kode mesin siap: ${ctx.gcodeFiles.map((f) => f.filename_hint).join(', ')}`);
    } else if (ctx.dxfEligible) {
      lines.push('- Berkas gambar koordinasi awal: DXF lembaran siap diekspor (belum berisi kode G-code pisau/kecepatan mesin).');
    } else {
      lines.push('- Berkas keluaran: belum tersedia, hitung ulang setelah menanyakan jenis mesin & stok pisau operator PT.');
    }

    if (ctx.camEligible && Array.isArray(ctx.safetyErrors) && ctx.safetyErrors.length) {
      lines.push('');
      lines.push('4. MASALAH YANG MASIH HARUS DIKONFIRMASI:');
      ctx.safetyErrors.forEach((e) => {
        lines.push(`- ${translateSafetyCheck(e).title} (${e.message || e.code})`);
      });
    }

    lines.push('');
    lines.push('CATATAN KEAMANAN: Simulasi perangkat lunak belum menggantikan uji coba mesin CNC fisik PT. Operator PT wajib memastikan diameter pisau, panjang penjepitan, RPM, dan kecepatan potong sebelum memulai.');
    return lines.join('\n');
  }

  function describeCutterEffect(tool) {
    if (!tool || typeof tool !== 'object') {
      return {
        shortType: 'Mata Pisau CNC',
        effectText: 'Pilih salah satu mata pisau untuk melihat arah spiral dan perbandingan bilah tajam terhadap tebal papan.'
      };
    }
    const type = String(tool.tool_type || 'end_mill');
    const dir = String(tool.cut_direction || '');
    if (type === 'compression' || dir === 'compression') {
      return {
        shortType: 'Spiral Kompresi (Naik + Turun)',
        effectText: 'Ujung bawah menarik serat ke atas sedangkan bagian atas menekan serat ke bawah, sehingga tepi atas dan bawah papan HPL atau tripleks sama-sama rapi tanpa gompal.'
      };
    }
    if (type === 'down_cut' || dir === 'downcut') {
      return {
        shortType: 'Spiral Down-cut (Tekan Bawah)',
        effectText: 'Alur spiral mendorong serbuk ke bawah sehingga bibir atas potongan atau alur kantong tetap mulus, cocok untuk papan berlapis.'
      };
    }
    if (type === 'ball_nose' || type === 'tapered_ball') {
      return {
        shortType: type === 'tapered_ball' ? 'Ujung Bulat Tirus (Ukiran)' : 'Ujung Bulat (3D)',
        effectText: 'Ujung setengah bola mengukir lengkungan permukaan 3 dimensi secara halus tanpa menyisakan undakan tajam.'
      };
    }
    if (type === 'v_bit') {
      return {
        shortType: `Pisau Huruf V ${fmt(tool.v_angle_deg || 90, 0)}°`,
        effectText: 'Ujung runcing bersudut membentuk alur lancip untuk huruf, garis motif, dan talang tepi miring.'
      };
    }
    if (type === 'drill' || type === 'forstner') {
      return {
        shortType: type === 'forstner' ? 'Bor Forstner (Engsel)' : 'Mata Bor Pasak',
        effectText: 'Membuat lubang bulat tegak lurus untuk pasak posisi dua sisi atau dudukan engsel.'
      };
    }
    return {
      shortType: dir === 'straight' ? 'Bilah Lurus' : 'Spiral Up-cut (Tarik Atas)',
      effectText: 'Alur spiral menarik serbuk kayu ke atas sehingga alur potong cepat bersih dan bilah tetap dingin, cocok untuk pemotongan tembus atau kayu solid.'
    };
  }

  window.SketBeginner = {
    THICK_BOARD_MM,
    SMALL_PART_MM,
    MATERIAL_PASS_MULT,
    MATERIAL_LABELS,
    MACHINE_LABELS,
    effectiveFluteMm,
    isValidCuttingTool,
    compressionHplEntry,
    checkToolEligibility,
    analyzeBoards,
    recommendTools,
    describeCutterEffect,
    translateSafetyCheck,
    buildOperatorSummary
  };
})();
