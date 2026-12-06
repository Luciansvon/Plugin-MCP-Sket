# frozen_string_literal: true

require 'json'

module BimaPlugin_sket_cnc
  module ToolLibrary
    DICT = 'sket_cnc' unless const_defined?(:DICT, false)

    module_function

    def fallback_tools
      [
        { 'id' => 'endmill_3', 'number' => 1, 'name' => 'Pisau Rata 3 mm', 'tool_type' => 'end_mill',
          'diameter_mm' => 3.0, 'flutes' => 2, 'v_angle_deg' => 0.0, 'pass_depth_mm' => 2.0,
          'stepover_pct' => 40.0, 'feed_rate_mm_min' => 900.0, 'plunge_rate_mm_min' => 300.0, 'spindle_rpm' => 16000 },
        { 'id' => 'endmill_6', 'number' => 2, 'name' => 'Pisau Rata 6 mm', 'tool_type' => 'end_mill',
          'diameter_mm' => 6.0, 'flutes' => 2, 'v_angle_deg' => 0.0, 'pass_depth_mm' => 3.5,
          'stepover_pct' => 45.0, 'feed_rate_mm_min' => 1400.0, 'plunge_rate_mm_min' => 450.0, 'spindle_rpm' => 15000 },
        { 'id' => 'endmill_8', 'number' => 3, 'name' => 'Pisau Rata 8 mm', 'tool_type' => 'end_mill',
          'diameter_mm' => 8.0, 'flutes' => 2, 'v_angle_deg' => 0.0, 'pass_depth_mm' => 4.5,
          'stepover_pct' => 45.0, 'feed_rate_mm_min' => 1600.0, 'plunge_rate_mm_min' => 500.0, 'spindle_rpm' => 14000 },
        { 'id' => 'ball_6', 'number' => 4, 'name' => 'Pisau Bulat 6 mm', 'tool_type' => 'ball_nose',
          'diameter_mm' => 6.0, 'flutes' => 2, 'v_angle_deg' => 0.0, 'pass_depth_mm' => 2.5,
          'stepover_pct' => 15.0, 'feed_rate_mm_min' => 1200.0, 'plunge_rate_mm_min' => 400.0, 'spindle_rpm' => 16000 },
        { 'id' => 'vbit_90_12', 'number' => 5, 'name' => 'Pisau Huruf V 90° 12 mm', 'tool_type' => 'v_bit',
          'diameter_mm' => 12.0, 'flutes' => 2, 'v_angle_deg' => 90.0, 'pass_depth_mm' => 3.0,
          'stepover_pct' => 20.0, 'feed_rate_mm_min' => 1000.0, 'plunge_rate_mm_min' => 350.0, 'spindle_rpm' => 16000 },
        { 'id' => 'drill_5', 'number' => 6, 'name' => 'Mata Bor 5 mm', 'tool_type' => 'drill',
          'diameter_mm' => 5.0, 'flutes' => 2, 'v_angle_deg' => 118.0, 'pass_depth_mm' => 3.0,
          'stepover_pct' => 100.0, 'feed_rate_mm_min' => 600.0, 'plunge_rate_mm_min' => 250.0, 'spindle_rpm' => 10000 }
      ]
    end

    def fallback_materials
      [
        { 'id' => 'softwood', 'name' => 'Kayu Lunak (Pinus / Sengon)', 'feed_multiplier' => 1.0, 'pass_depth_multiplier' => 1.0, 'rpm_multiplier' => 1.0 },
        { 'id' => 'hardwood', 'name' => 'Kayu Keras (Jati / Mahoni / Sungkai)', 'feed_multiplier' => 0.72, 'pass_depth_multiplier' => 0.75, 'rpm_multiplier' => 0.95 },
        { 'id' => 'mdf', 'name' => 'Papan MDF / Tripleks', 'feed_multiplier' => 1.1, 'pass_depth_multiplier' => 1.0, 'rpm_multiplier' => 1.0 },
        { 'id' => 'acrylic', 'name' => 'Akrilik', 'feed_multiplier' => 0.65, 'pass_depth_multiplier' => 0.6, 'rpm_multiplier' => 0.8 }
      ]
    end

    def load(model)
      defaults = begin
        Backend.run_sync({ 'operation' => 'default_tool_library' })
      rescue Backend::Error
        { 'tools' => fallback_tools, 'materials' => fallback_materials }
      end

      tools = defaults['tools'] || fallback_tools
      material = 'softwood'
      if model&.respond_to?(:get_attribute)
        saved_json = model.get_attribute(DICT, 'tools_json')
        if saved_json.is_a?(String) && !saved_json.empty?
          parsed = JSON.parse(saved_json)
          tools = parsed if parsed.is_a?(Array) && !parsed.empty?
        end
        saved_mat = model.get_attribute(DICT, 'material')
        material = saved_mat if saved_mat.is_a?(String) && !saved_mat.empty?
      end
      { 'tools' => tools, 'materials' => defaults['materials'] || fallback_materials, 'material' => material }
    rescue JSON::ParserError
      { 'tools' => fallback_tools, 'materials' => fallback_materials, 'material' => 'softwood' }
    end

    def save(model, tools:, material: 'softwood', manage_operation: true)
      raise ArgumentError, 'Buka model SketchUp terlebih dahulu.' unless model

      valid_tools = validate_tools!(tools)
      mat = %w[softwood hardwood mdf acrylic].include?(material.to_s) ? material.to_s : 'softwood'

      model.start_operation('Sket CNC: Simpan Pustaka Pisau', true) if manage_operation
      model.set_attribute(DICT, 'tools_json', JSON.generate(valid_tools))
      model.set_attribute(DICT, 'material', mat)
      model.commit_operation if manage_operation
      { 'tools' => valid_tools, 'material' => mat }
    rescue StandardError
      model.abort_operation if manage_operation && model.respond_to?(:abort_operation)
      raise
    end

    def validate_tools!(tools)
      raise ArgumentError, 'Daftar mata pisau harus berupa array.' unless tools.is_a?(Array) && !tools.empty?

      tools.each_with_index.map do |t, idx|
        raise ArgumentError, 'Format mata pisau tidak valid.' unless t.is_a?(Hash)

        dia = t.fetch('diameter_mm', 6.0).to_f
        pass_d = t.fetch('pass_depth_mm', 3.0).to_f
        feed = t.fetch('feed_rate_mm_min', 1200.0).to_f
        plunge = t.fetch('plunge_rate_mm_min', 400.0).to_f
        raise ArgumentError, 'Diameter dan kecepatan pisau harus lebih dari 0.' if dia <= 0.0 || pass_d <= 0.0 || feed <= 0.0 || plunge <= 0.0

        {
          'id' => t['id'].to_s.empty? ? "tool_#{idx + 1}" : t['id'].to_s,
          'number' => t.fetch('number', idx + 1).to_i.clamp(1, 99),
          'name' => t['name'].to_s.strip.empty? ? "Pisau #{idx + 1}" : t['name'].to_s.strip,
          'tool_type' => %w[end_mill ball_nose v_bit drill].include?(t['tool_type'].to_s) ? t['tool_type'].to_s : 'end_mill',
          'diameter_mm' => dia,
          'flutes' => t.fetch('flutes', 2).to_i.clamp(1, 8),
          'v_angle_deg' => t.fetch('v_angle_deg', 90.0).to_f.clamp(0.0, 150.0),
          'pass_depth_mm' => pass_d,
          'stepover_pct' => t.fetch('stepover_pct', 40.0).to_f.clamp(5.0, 100.0),
          'feed_rate_mm_min' => feed,
          'plunge_rate_mm_min' => plunge,
          'spindle_rpm' => t.fetch('spindle_rpm', 15000).to_i.clamp(1000, 30000)
        }
      end
    end
  end
end
