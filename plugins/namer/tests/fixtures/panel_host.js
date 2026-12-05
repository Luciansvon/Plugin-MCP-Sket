(() => {
  "use strict";

  const state = {
    isolationActive: false,
    looseRadarActive: false,
    highlightUnnamed: false,
    thicknessHeatmapActive: false,
    hoverCardEnabled: true,
    hiddenLayersCount: 1,
    items: [
      {
        id: "100",
        path: "100",
        parentPath: "",
        depth: 0,
        hasChildren: true,
        type: "group",
        context: "",
        name: "Rangka",
        rawName: "Rangka",
        dims: "1600.0 mm x 800.0 mm x 2200.0 mm",
        widthMm: 1600,
        depthMm: 800,
        heightMm: 2200,
        unnamed: false,
        locked: false,
        sharedDef: false,
        nonUniformScale: false,
        oddDimension: false,
        visState: "solid",
        ancestorHidden: false,
        layerName: "Untagged",
        layerHidden: false
      },
      {
        id: "101",
        path: "100.101",
        parentPath: "100",
        depth: 1,
        hasChildren: false,
        type: "group",
        context: "Rangka",
        name: "DaunMeja",
        rawName: "DaunMeja",
        dims: "1600.0 mm x 800.0 mm x 30.0 mm",
        widthMm: 1600,
        depthMm: 800,
        heightMm: 30,
        unnamed: false,
        locked: false,
        sharedDef: false,
        nonUniformScale: false,
        oddDimension: false,
        visState: "solid",
        ancestorHidden: false,
        layerName: "Untagged",
        layerHidden: false
      },
      {
        id: "102",
        path: "100.102",
        parentPath: "100",
        depth: 1,
        hasChildren: false,
        type: "component",
        context: "Rangka",
        name: "Grup Tanpa Nama",
        rawName: "",
        dims: "60.0 mm x 60.0 mm x 2200.0 mm",
        widthMm: 60,
        depthMm: 60,
        heightMm: 2200,
        unnamed: true,
        locked: false,
        sharedDef: true,
        nonUniformScale: true,
        oddDimension: false,
        visState: "solid",
        ancestorHidden: false,
        layerName: "Untagged",
        layerHidden: false
      }
    ],
    presets: [
      { slot: 1, label: "Struktur", count: 0, saved: false },
      { slot: 2, label: "Furnitur", count: 0, saved: false },
      { slot: 3, label: "Tanpa Plafon", count: 0, saved: false },
      { slot: 4, label: "Setelan 4", count: 0, saved: false }
    ],
    abOptions: [
      {
        key: "|dapur",
        label: "Dapur",
        context: "",
        path_a: "201",
        path_b: "202",
        active: "A"
      }
    ]
  };

  function sendState() {
    window.PulginNamerUI.setState({
      items: state.items,
      isolationActive: state.isolationActive,
      looseRadarActive: state.looseRadarActive,
      highlightUnnamed: state.highlightUnnamed,
      thicknessHeatmapActive: state.thicknessHeatmapActive,
      hoverCardEnabled: state.hoverCardEnabled,
      hiddenLayersCount: state.hiddenLayersCount,
      presets: state.presets,
      abOptions: state.abOptions,
      mcpConnected: true,
      modelTitle: "Meja Sketsa Modular"
    });
  }

  window.sketchup = {
    refresh_entities() {
      setTimeout(sendState, 20);
    },
    cycle_visibility(path) {
      const order = ["solid", "ghost", "hidden"];
      const item = state.items.find((i) => i.path === path);
      if (item) {
        item.visState = order[(order.indexOf(item.visState) + 1) % order.length];
      }
      setTimeout(sendState, 20);
    },
    bulk_visibility(raw) {
      const p = JSON.parse(raw);
      (p.paths || []).forEach((path) => {
        const item = state.items.find((i) => i.path === path);
        if (item && !item.locked) item.visState = p.state;
      });
      setTimeout(sendState, 20);
    },
    bulk_select() {},
    select_entity() {},
    rename_entity(raw) {
      const p = JSON.parse(raw);
      const item = state.items.find((i) => i.path === p.path);
      if (item) {
        item.name = p.name;
        item.rawName = p.name;
        item.unnamed = false;
      }
      setTimeout(sendState, 20);
    },
    focus_entity(path) {
      window.PulginNamerUI.setFocus({ path, message: "" });
    },
    clear_focus() {
      window.PulginNamerUI.setFocus({ path: null, message: "" });
    },
    unhide_all_deep() {
      state.items.forEach((i) => { i.visState = "solid"; });
      setTimeout(sendState, 20);
    },
    unhide_layers() {
      state.hiddenLayersCount = 0;
      setTimeout(sendState, 20);
    },
    toggle_isolate() {
      state.isolationActive = !state.isolationActive;
      setTimeout(sendState, 20);
    },
    toggle_unnamed_highlight() {
      state.highlightUnnamed = !state.highlightUnnamed;
      setTimeout(sendState, 20);
    },
    toggle_thickness_heatmap() {
      state.thicknessHeatmapActive = !state.thicknessHeatmapActive;
      setTimeout(sendState, 20);
    },
    toggle_hover_card() {
      state.hoverCardEnabled = !state.hoverCardEnabled;
      setTimeout(sendState, 20);
    },
    find_identical_groups() {
      window.PulginNamerUI.setIdenticalResult({
        ok: true,
        reference_name: "DaunMeja",
        match_count: 2,
        mergeable_count: 2
      });
    },
    merge_identical_groups() {
      window.PulginNamerUI.setIdenticalResult({
        ok: true,
        merged_count: 2,
        skipped_rotated_count: 0,
        component_name: "DaunMeja"
      });
    },
    sync_names_to_tags() {
      setTimeout(sendState, 20);
    },
    save_preset(raw) {
      const p = JSON.parse(raw);
      const slot = state.presets.find((s) => s.slot === p.slot);
      if (slot) slot.saved = true;
      setTimeout(sendState, 20);
    },
    rename_preset(raw) {
      const p = JSON.parse(raw);
      const slot = state.presets.find((s) => s.slot === p.slot);
      if (slot) slot.label = p.label;
      setTimeout(sendState, 20);
    },
    delete_preset(slotNum) {
      const slot = state.presets.find((s) => s.slot === Number(slotNum));
      if (slot) slot.saved = false;
      setTimeout(sendState, 20);
    },
    apply_preset() {
      setTimeout(sendState, 20);
    },
    switch_ab_option(raw) {
      const p = JSON.parse(raw);
      const opt = state.abOptions.find((o) => o.key === p.key);
      if (opt) opt.active = p.choice;
      setTimeout(sendState, 20);
    },
    toggle_loose_radar() {
      state.looseRadarActive = !state.looseRadarActive;
      setTimeout(sendState, 20);
    },
    select_loose_geometry() {},
    group_loose_geometry() {
      setTimeout(sendState, 20);
    },
    start_sequence_mode(raw) {
      const cfg = JSON.parse(raw);
      window.PulginNamerUI.setSequenceStatus(cfg);
    },
    stop_sequence_mode() {
      window.PulginNamerUI.setSequenceStatus(null);
    },
    preview_batch_rename() {
      window.PulginNamerUI.setBatchPreview([
        { old_name: "DaunMeja", new_name: "Kabinet_1600x800x30_01", locked: false }
      ]);
    },
    apply_batch_rename() {
      setTimeout(sendState, 20);
    },
    run_health_scan() {
      window.PulginNamerUI.setHealthReport({
        ok: true,
        status: "perlu_rapikan",
        summary: {
          loose_geometry: 2,
          reversed_faces_groups: 0,
          unnamed_objects: 1,
          far_outliers: 0,
          non_uniform_scaled: 1,
          total_issues: 4
        },
        reversed_faces: [],
        far_outliers: [],
        non_uniform_scaled: [
          { path: "100.102", name: "Grup Tanpa Nama", context: "Rangka", kind: "scale", issue: "Skala sumbu tidak seragam" }
        ],
        unnamed_objects: [
          { path: "100.102", name: "Grup Tanpa Nama", context: "Rangka", kind: "unnamed", issue: "Belum diberi nama khusus" }
        ]
      });
    },
    activate_hud_tool() {}
  };
})();
