(() => {
  "use strict";
  const $ = id => document.getElementById(id);
  const workspace = $("workspace");
  if (!workspace) return;

  const click = id => { const el = $(id); if (el) el.click(); };
  const change = (id, value) => {
    const el = $(id);
    if (!el) return;
    el.value = value;
    el.dispatchEvent(new Event("change", { bubbles: true }));
  };

  // Ribbon tabs and collapse.
  for (const tab of document.querySelectorAll("[data-rtab]")) {
    tab.addEventListener("click", () => {
      for (const other of document.querySelectorAll("[data-rtab]")) {
        const active = other === tab;
        other.classList.toggle("active", active);
        other.setAttribute("aria-selected", String(active));
        const pane = $("rtab-" + other.dataset.rtab);
        if (pane) pane.hidden = !active;
      }
    });
  }
  let userToggledRibbon = false;
  let userToggledInspector = false;
  const syncAdaptiveChrome = () => {
    if (!userToggledRibbon) {
      $("ribbonWrapper")?.classList.toggle("collapsed", window.innerHeight < 620);
    }
    if (!userToggledInspector) {
      workspace.classList.toggle("inspector-hidden", window.innerWidth < 960);
    }
  };
  $("btnCollapseRibbon")?.addEventListener("click", () => {
    userToggledRibbon = true;
    $("ribbonWrapper").classList.toggle("collapsed");
  });
  window.addEventListener("resize", syncAdaptiveChrome);
  syncAdaptiveChrome();

  // Furniture block palette.
  const large = () => window.innerWidth > 1050;
  const setPalette = open => {
    workspace.classList.toggle("palette-closed", !open && large());
    workspace.classList.toggle("palette-open", open && !large());
  };
  const togglePalette = () => setPalette(!(workspace.classList.contains(large() ? "palette-closed" : "palette-open")));
  $("btnTogglePalette")?.addEventListener("click", togglePalette);
  $("btnClosePalette")?.addEventListener("click", () => setPalette(false));

  // Rail shortcuts & canvas nav-bar zoom controls.
  $("rail-zoom")?.addEventListener("click", () => click("zoom-home"));
  $("nav-fit")?.addEventListener("click", () => click("zoom-home"));
  const zoomCanvas = deltaY => {
    const root = $("canvas-root");
    if (!root) return;
    const box = root.getBoundingClientRect();
    root.dispatchEvent(new WheelEvent("wheel", {
      deltaY,
      clientX: box.left + box.width / 2,
      clientY: box.top + box.height / 2,
      bubbles: true,
      cancelable: true
    }));
  };
  $("nav-zoom-in")?.addEventListener("click", () => zoomCanvas(-120));
  $("nav-zoom-out")?.addEventListener("click", () => zoomCanvas(120));

  // Ribbon actions that relay to existing controls.
  const actions = {
    save: () => click("save"),
    undo: () => click("undo"),
    redo: () => click("redo"),
    export: () => click("export"),
    sync: () => click("sync"),
    "zoom-home": () => click("zoom-home"),
    "bom-balloons": () => click("bom-balloons"),
    grid: () => click("grid"),
    palette: togglePalette,
    ruler: event => {
      const hidden = document.body.classList.toggle("rulers-hidden");
      event.currentTarget.setAttribute("aria-pressed", String(!hidden));
      window.EcoDraft?.repaint?.();
    },
    inspector: () => { userToggledInspector = true; workspace.classList.toggle("inspector-hidden"); }
  };
  for (const button of document.querySelectorAll("[data-action]")) {
    button.addEventListener("click", event => actions[button.dataset.action]?.(event));
  }
  for (const button of document.querySelectorAll("[data-gotab]")) {
    button.addEventListener("click", () => document.querySelector(`.insp-tab[data-tab="${button.dataset.gotab}"]`)?.click());
  }

  // Palette entries place real 2D symbols through the existing SYMBOL command.
  // The saved-block INSERT command stays in the inspector for blocks the user created.
  for (const button of document.querySelectorAll("[data-symbol]")) {
    button.addEventListener("click", () => {
      change("symbol", button.dataset.symbol);
      document.querySelector('button[data-cmd="SYMBOL"]')?.click();
    });
  }

  // Scale and render pills drive the real sheet/viewport fields.
  const customScale = $("ribbon-scale-custom");
  const pressGroup = (button, key) => {
    for (const other of document.querySelectorAll(`[${key}]`)) other.setAttribute("aria-pressed", String(other === button));
  };
  for (const button of document.querySelectorAll("[data-scale]")) {
    button.addEventListener("click", () => {
      change("scale", button.dataset.scale);
      if (customScale) customScale.value = button.dataset.scale;
      pressGroup(button, "data-scale");
    });
  }
  for (const button of document.querySelectorAll("[data-rmode]")) {
    button.addEventListener("click", () => {
      const mode = button.dataset.rmode === "Vektor" ? "vector" : button.dataset.rmode === "Hybrid" ? "hybrid" : "shaded";
      change("viewport-render", mode);
      change("render-mode", mode);
      window.EcoDraft?.setRenderAll?.(mode);
      pressGroup(button, "data-rmode");
    });
  }
  customScale?.addEventListener("change", () => change("scale", customScale.value.trim()));
  customScale?.addEventListener("keydown", event => { if (event.key === "Enter") change("scale", customScale.value.trim()); });

  // Command history: keep the last few entered commands visible.
  const history = $("cmdHistory");
  $("command-input")?.addEventListener("keydown", event => {
    if (event.key !== "Enter" || !history) return;
    const value = event.target.value.trim();
    if (!value) return;
    const lines = history.textContent.split("\n").filter(Boolean);
    lines.push(">_ " + value);
    history.textContent = lines.slice(-3).join("\n");
  }, true);

  // Status-bar mode follows the active tool.
  const mode = $("stMode");
  const setMode = text => { if (mode) mode.textContent = "Mode: " + text; };
  for (const button of document.querySelectorAll("button[data-cmd], #select-tool")) {
    button.addEventListener("click", () => setMode(button.dataset.cmd || "Pilih"));
  }

  // Ruler hairlines track the cursor without touching pointer coordinates.
  const canvas = $("canvas-root");
  const wrapper = document.querySelector(".viewport-wrapper");
  canvas?.addEventListener("pointermove", event => {
    if (!wrapper) return;
    const box = wrapper.getBoundingClientRect();
    document.documentElement.style.setProperty("--hair-x", (event.clientX - box.left) + "px");
    document.documentElement.style.setProperty("--hair-y", (event.clientY - box.top) + "px");
  });
  canvas?.addEventListener("pointerleave", () => {
    document.documentElement.style.setProperty("--hair-x", "-100px");
    document.documentElement.style.setProperty("--hair-y", "-100px");
  });

  // Keep the floating zoom readout in sync with the canvas caption.
  const zoom = $("zoom-caption");
  const syncZoom = () => { $("nav-zoom-val").textContent = zoom.textContent; };
  if (zoom && window.MutationObserver) new MutationObserver(syncZoom).observe(zoom, { childList: true, characterData: true, subtree: true });
  syncZoom();

  // Layer selectors in the ribbon and property tab mirror the real active layer.
  const activeLayer = $("active-layer");
  const propLayer = $("prop-layer-view");
  const ribbonLayer = $("ribbon-layer-select");
  const mirrorLayers = () => {
    if (!activeLayer) return;
    for (const target of [propLayer, ribbonLayer]) {
      if (!target) continue;
      target.replaceChildren(...Array.from(activeLayer.options, option => new Option(option.text, option.value)));
      target.value = activeLayer.value;
    }
  };
  activeLayer?.addEventListener("change", mirrorLayers);
  propLayer?.addEventListener("change", () => change("active-layer", propLayer.value));
  ribbonLayer?.addEventListener("change", () => change("active-layer", ribbonLayer.value));
  mirrorLayers();
})();
