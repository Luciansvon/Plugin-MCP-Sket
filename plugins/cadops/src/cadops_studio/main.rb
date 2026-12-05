# frozen_string_literal: true

require_relative '../cadops_studio'
require_relative 'ui/dialog_controller'
require_relative 'ecosystem_bridge'

module Bima
  module CadOps
    def self.open_panel
      (@dialog_controller ||= DialogController.new).show
    end

    def self.open_panel_at(tab: nil, submode: nil, activate_tool: nil)
      ctrl = (@dialog_controller ||= DialogController.new)
      ctrl.show_at(tab: tab, submode: submode, activate_tool: activate_tool)
    end

    def self.run_quick_close_holes
      model = Sketchup.active_model
      if model&.valid? && Array(model.selection).count { |e| e.valid? && InstanceResolver.container?(e) } == 1
        res = API.close_holes(model, component_mode: @dialog_controller&.component_mode || 'unique', manage_operation: true)
        @dialog_controller&.refresh_from_hub
        if res['faces_added'].to_i.positive? || res['stray_removed'].to_i.positive?
          @dialog_controller&.send(:push_toast, "Closed #{res['faces_added']} holes (#{res['manifold'] ? 'Solid OK' : 'Checked'}).", 'success')
        else
          @dialog_controller&.send(:push_toast, 'Already solid (no open holes).', 'info')
        end
        return
      end
      open_panel_at(tab: 'tools', submode: 'close_hole')
    rescue ArgumentError => error
      open_panel_at(tab: 'tools', submode: 'close_hole')
      @dialog_controller&.send(:push_toast, error.message, 'warn')
    end

    def self.run_quick_clean
      model = Sketchup.active_model
      if model&.valid? && Array(model.selection).count { |e| e.valid? && InstanceResolver.container?(e) } == 1
        res = API.sanitize_mesh(model, component_mode: @dialog_controller&.component_mode || 'unique', manage_operation: true)
        @dialog_controller&.refresh_from_hub
        @dialog_controller&.send(:push_toast, "Cleaned #{res['removed_stray_edges']} stray, #{res['removed_coplanar_edges']} coplanar.", 'success')
        return
      end
      open_panel_at(tab: 'tools', submode: 'clean')
    rescue ArgumentError => error
      open_panel_at(tab: 'tools', submode: 'clean')
      @dialog_controller&.send(:push_toast, error.message, 'warn')
    end

    def self.reload_panel
      was_visible = @dialog_controller&.visible?
      @dialog_controller&.close_for_reload
      @dialog_controller = DialogController.new
      @dialog_controller.show if was_visible
    end

    def self.on_model_changed(_model, _command)
      @dialog_controller&.refresh_from_hub
    end

    def self.build_toolbar_command(title:, tip:, icon:, &action)
      cmd = UI::Command.new(title, &action)
      cmd.tooltip = title
      cmd.status_bar_text = tip
      svg_path = File.join(__dir__, 'assets', icon)
      fallback_16 = File.join(__dir__, 'assets', 'cadops-16.png')
      fallback_24 = File.join(__dir__, 'assets', 'cadops-24.png')
      cmd.small_icon = File.exist?(svg_path) ? svg_path : fallback_16
      cmd.large_icon = File.exist?(svg_path) ? svg_path : fallback_24
      cmd
    end

    unless file_loaded?(__FILE__)
      panel_cmd = build_toolbar_command(title: 'CadOps Studio', tip: 'Open Ribbon / Panel studio.', icon: 'tool-panel.svg') { open_panel }
      UI.menu('Extensions').add_item(panel_cmd)

      @toolbar = UI::Toolbar.new(NAME)
      @toolbar.add_item(panel_cmd)
      @toolbar.add_separator
      @toolbar.add_item(build_toolbar_command(title: 'Bevel', tip: 'Bevel & edge profiles (Fillet, Chamfer, Cove, Ogee).', icon: 'tool-bevel.svg') { open_panel_at(tab: 'bevel', activate_tool: :bevel) })
      @toolbar.add_separator
      @toolbar.add_item(build_toolbar_command(title: 'Loft', tip: 'Connect 2+ profiles into a smooth 3D loft.', icon: 'tool-loft.svg') { open_panel_at(tab: 'create', submode: 'loft') })
      @toolbar.add_item(build_toolbar_command(title: 'Shell', tip: 'Hollow a solid with uniform wall thickness.', icon: 'tool-shell.svg') { open_panel_at(tab: 'create', submode: 'shell') })
      @toolbar.add_item(build_toolbar_command(title: 'Thicken', tip: 'Give thickness to curved or flat surfaces.', icon: 'tool-thicken.svg') { open_panel_at(tab: 'create', submode: 'thicken') })
      @toolbar.add_separator
      @toolbar.add_item(build_toolbar_command(title: 'Deform', tip: 'Taper, Bend, Twist, Shear, or Stretch.', icon: 'tool-deform.svg') { open_panel_at(tab: 'deform') })
      @toolbar.add_separator
      @toolbar.add_item(build_toolbar_command(title: 'Boolean', tip: 'Subtract, Union, Intersect, or Split.', icon: 'tool-boolean.svg') { open_panel_at(tab: 'boolean', submode: 'subtract', activate_tool: :boolean) })
      @toolbar.add_item(build_toolbar_command(title: 'Slice', tip: 'Slice a solid along X, Y, or Z plane.', icon: 'tool-slice.svg') { open_panel_at(tab: 'boolean', submode: 'slice') })
      @toolbar.add_separator
      @toolbar.add_item(build_toolbar_command(title: 'Close Hole', tip: 'Close open holes on selected object in 1 click.', icon: 'tool-close-hole.svg') { run_quick_close_holes })
      @toolbar.add_item(build_toolbar_command(title: 'Clean Mesh', tip: 'Remove stray and coplanar edges in 1 click.', icon: 'tool-clean.svg') { run_quick_clean })
      @toolbar.add_item(build_toolbar_command(title: 'Mirror', tip: 'Mirror across X, Y, or Z axis.', icon: 'tool-mirror.svg') { open_panel_at(tab: 'tools', submode: 'mirror') })

      case @toolbar.get_last_state
      when TB_NEVER_SHOWN then @toolbar.show
      when TB_VISIBLE then @toolbar.restore
      end
      file_loaded(__FILE__)
    end

    EcosystemBridge.register!(
      open_panel: method(:open_panel),
      on_reload: method(:reload_panel),
      on_model_changed: method(:on_model_changed)
    )
  end
end
