(() => {
  const id = "b00b0000000000000000000000000042";
  const model = {
    model_id: id,
    title: "Model uji",
    editing_group: false,
    units: "mm",
    read_only: false,
    sketchup_version: "23.0.419",
  };
  const group = {
    id: "42",
    name: "Balok",
    material: null,
    bounds_mm: { min: [0, 0, 0], max: [600, 350, 25] },
  };
  const pixel = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jR1sAAAAASUVORK5CYII=";
  const ecosystemPlugins = [
    { id: "pulgin_namer", name: "Sket Namer", version: "0.6.0", tool_count: 10, can_open_panel: true },
  ];
  let connected = false;
  let readOnly = false;
  window.sketchup = {
    panel_request(raw) {
      const message = JSON.parse(raw);
      const reply = { id: message.id };
      const args = message.arguments.arguments;
      if (message.action === "status") {
        reply.result = { model: { ...model, read_only: readOnly }, bridge_running: connected, read_only: readOnly, ecosystem_plugins: ecosystemPlugins };
      } else if (message.action === "start_bridge" || message.action === "stop_bridge") {
        connected = message.action === "start_bridge";
        reply.result = { model: { ...model, read_only: readOnly }, bridge_running: connected, read_only: readOnly, ecosystem_plugins: ecosystemPlugins };
      } else if (message.action === "set_read_only") {
        readOnly = !!message.arguments.enabled;
        reply.result = { model: { ...model, read_only: readOnly }, bridge_running: connected, read_only: readOnly, ecosystem_plugins: ecosystemPlugins };
      } else if (message.action === "open_plugin_panel" && message.arguments.plugin_id === "pulgin_namer") {
        window.lastOpenedPlugin = message.arguments.plugin_id;
        reply.result = { opened: true };
      } else if (message.action === "command" && message.arguments.command === "get_model_info") {
        reply.result = { ...model, read_only: readOnly };
      } else if (args.model_id !== id) {
        reply.error = { code: "model_changed" };
      } else {
        switch (message.arguments.command) {
          case "create_box":
            if (args.width_mm === 600 && args.depth_mm === 350 && args.height_mm === 25) reply.result = group;
            break;
          case "create_cylinder":
            reply.result = { ...group, id: "44", name: args.name || "Silinder" };
            break;
          case "rotate_group":
          case "select_group":
            reply.result = group;
            break;
          case "duplicate_group":
            reply.result = { model_id: id, groups: [{ ...group, id: "45" }] };
            break;
          case "delete_group":
            reply.result = { id: args.group_id, deleted: true };
            break;
          case "undo":
            reply.result = { model_id: id, undone: true };
            break;
          case "create_material":
            reply.result = { name: args.name, color_hex: args.color_hex, opacity: args.opacity ?? 1 };
            break;
          case "apply_material":
            reply.error = { code: "not_found", message: "Grup tidak ditemukan." };
            break;
          case "list_groups":
            reply.result = args.offset === 0
              ? { groups: [group], next_offset: 1 }
              : { groups: [{ ...group, id: "43", name: "Kaki" }], next_offset: null };
            break;
          case "render_view":
            reply.result = { path: "C:/Example/renders/preview.png", width_px: 1280, height_px: 960, png_base64: pixel };
            break;
        }
      }
      if (!reply.result && !reply.error) reply.error = { message: "Permintaan uji tidak dikenal." };
      setTimeout(() => window.BimaSketPanel.receive(reply), 120);
    },
  };
})();
