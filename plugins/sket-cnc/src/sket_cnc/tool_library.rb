# frozen_string_literal: true

require 'json'

module BimaPlugin_sket_cnc
  module ToolLibrary
    DICT = 'sket_cnc' unless const_defined?(:DICT, false)
    CATALOG_PATH = File.join(__dir__, 'tool_catalog.json').freeze
    CAM_TOOL_TYPES = %w[end_mill ball_nose v_bit drill compression down_cut forstner tapered_ball roundover keyhole surfacing].freeze
    TOOL_TYPES = (CAM_TOOL_TYPES + %w[o_flute dovetail bowl_tray]).freeze

    module_function

    def fallback_tools
      [
        { 'id' => 'endmill_3', 'number' => 1, 'name' => 'Pisau Rata 3 mm (Up-cut)', 'tool_type' => 'end_mill',
          'diameter_mm' => 3.0, 'flutes' => 2, 'v_angle_deg' => 0.0, 'pass_depth_mm' => 2.0,
          'stepover_pct' => 40.0, 'feed_rate_mm_min' => 950.0, 'plunge_rate_mm_min' => 300.0, 'spindle_rpm' => 16000,
          'shank_diameter_mm' => 3.175, 'flute_length_mm' => 15.0, 'cut_direction' => 'upcut', 'tip_radius_mm' => 0.0 },
        { 'id' => 'endmill_6', 'number' => 2, 'name' => 'Pisau Rata 6 mm (Up-cut)', 'tool_type' => 'end_mill',
          'diameter_mm' => 6.0, 'flutes' => 2, 'v_angle_deg' => 0.0, 'pass_depth_mm' => 3.5,
          'stepover_pct' => 45.0, 'feed_rate_mm_min' => 1450.0, 'plunge_rate_mm_min' => 450.0, 'spindle_rpm' => 15000,
          'shank_diameter_mm' => 6.0, 'flute_length_mm' => 22.0, 'cut_direction' => 'upcut', 'tip_radius_mm' => 0.0 },
        { 'id' => 'endmill_8', 'number' => 3, 'name' => 'Pisau Rata 8 mm (Up-cut)', 'tool_type' => 'end_mill',
          'diameter_mm' => 8.0, 'flutes' => 2, 'v_angle_deg' => 0.0, 'pass_depth_mm' => 4.5,
          'stepover_pct' => 45.0, 'feed_rate_mm_min' => 1700.0, 'plunge_rate_mm_min' => 500.0, 'spindle_rpm' => 14000,
          'shank_diameter_mm' => 8.0, 'flute_length_mm' => 28.0, 'cut_direction' => 'upcut', 'tip_radius_mm' => 0.0 },
        { 'id' => 'comp_6', 'number' => 4, 'name' => 'Compression 6 mm (HPL/Plywood)', 'tool_type' => 'compression',
          'diameter_mm' => 6.0, 'flutes' => 2, 'v_angle_deg' => 0.0, 'pass_depth_mm' => 6.0,
          'stepover_pct' => 45.0, 'feed_rate_mm_min' => 1400.0, 'plunge_rate_mm_min' => 400.0, 'spindle_rpm' => 16000,
          'shank_diameter_mm' => 6.0, 'flute_length_mm' => 22.0, 'cut_direction' => 'compression', 'upcut_length_mm' => 5.5, 'tip_radius_mm' => 0.0 },
        { 'id' => 'comp_8', 'number' => 5, 'name' => 'Compression 8 mm (Produksi)', 'tool_type' => 'compression',
          'diameter_mm' => 8.0, 'flutes' => 2, 'v_angle_deg' => 0.0, 'pass_depth_mm' => 8.0,
          'stepover_pct' => 45.0, 'feed_rate_mm_min' => 1650.0, 'plunge_rate_mm_min' => 450.0, 'spindle_rpm' => 15000,
          'shank_diameter_mm' => 8.0, 'flute_length_mm' => 28.0, 'cut_direction' => 'compression', 'upcut_length_mm' => 7.0, 'tip_radius_mm' => 0.0 },
        { 'id' => 'downcut_6', 'number' => 6, 'name' => 'Down-cut 6 mm (Dado/Groove)', 'tool_type' => 'down_cut',
          'diameter_mm' => 6.0, 'flutes' => 2, 'v_angle_deg' => 0.0, 'pass_depth_mm' => 3.0,
          'stepover_pct' => 40.0, 'feed_rate_mm_min' => 1200.0, 'plunge_rate_mm_min' => 350.0, 'spindle_rpm' => 16000,
          'shank_diameter_mm' => 6.0, 'flute_length_mm' => 22.0, 'cut_direction' => 'downcut', 'tip_radius_mm' => 0.0 },
        { 'id' => 'drill_5', 'number' => 7, 'name' => 'Mata Bor 5 mm (Shelf Pin)', 'tool_type' => 'drill',
          'diameter_mm' => 5.0, 'flutes' => 2, 'v_angle_deg' => 118.0, 'pass_depth_mm' => 3.0,
          'stepover_pct' => 100.0, 'feed_rate_mm_min' => 600.0, 'plunge_rate_mm_min' => 250.0, 'spindle_rpm' => 4500,
          'shank_diameter_mm' => 10.0, 'flute_length_mm' => 35.0, 'cut_direction' => 'upcut', 'tip_radius_mm' => 0.0 },
        { 'id' => 'drill_8', 'number' => 8, 'name' => 'Mata Bor 8 mm (Dowel)', 'tool_type' => 'drill',
          'diameter_mm' => 8.0, 'flutes' => 2, 'v_angle_deg' => 118.0, 'pass_depth_mm' => 3.5,
          'stepover_pct' => 100.0, 'feed_rate_mm_min' => 550.0, 'plunge_rate_mm_min' => 220.0, 'spindle_rpm' => 3800,
          'shank_diameter_mm' => 10.0, 'flute_length_mm' => 35.0, 'cut_direction' => 'upcut', 'tip_radius_mm' => 0.0 },
        { 'id' => 'forstner_15', 'number' => 9, 'name' => 'Bor Forstner 15 mm (Minifix)', 'tool_type' => 'forstner',
          'diameter_mm' => 15.0, 'flutes' => 2, 'v_angle_deg' => 180.0, 'pass_depth_mm' => 2.0,
          'stepover_pct' => 60.0, 'feed_rate_mm_min' => 500.0, 'plunge_rate_mm_min' => 200.0, 'spindle_rpm' => 2400,
          'shank_diameter_mm' => 10.0, 'flute_length_mm' => 18.0, 'cut_direction' => 'straight', 'tip_radius_mm' => 0.0 },
        { 'id' => 'forstner_35', 'number' => 10, 'name' => 'Bor Forstner 35 mm (Engsel)', 'tool_type' => 'forstner',
          'diameter_mm' => 35.0, 'flutes' => 2, 'v_angle_deg' => 180.0, 'pass_depth_mm' => 1.5,
          'stepover_pct' => 60.0, 'feed_rate_mm_min' => 400.0, 'plunge_rate_mm_min' => 150.0, 'spindle_rpm' => 1200,
          'shank_diameter_mm' => 10.0, 'flute_length_mm' => 16.0, 'cut_direction' => 'straight', 'tip_radius_mm' => 0.0 },
        { 'id' => 'ball_6', 'number' => 11, 'name' => 'Pisau Bulat 6 mm (3D)', 'tool_type' => 'ball_nose',
          'diameter_mm' => 6.0, 'flutes' => 2, 'v_angle_deg' => 0.0, 'pass_depth_mm' => 2.5,
          'stepover_pct' => 15.0, 'feed_rate_mm_min' => 1350.0, 'plunge_rate_mm_min' => 420.0, 'spindle_rpm' => 16000,
          'shank_diameter_mm' => 6.0, 'flute_length_mm' => 22.0, 'cut_direction' => 'upcut', 'tip_radius_mm' => 3.0 },
        { 'id' => 'taper_ball_r1', 'number' => 12, 'name' => 'Tapered Ball Nose R1.0 (Ukiran)', 'tool_type' => 'tapered_ball',
          'diameter_mm' => 6.0, 'flutes' => 2, 'v_angle_deg' => 5.26, 'pass_depth_mm' => 1.2,
          'stepover_pct' => 12.0, 'feed_rate_mm_min' => 900.0, 'plunge_rate_mm_min' => 280.0, 'spindle_rpm' => 18000,
          'shank_diameter_mm' => 6.0, 'flute_length_mm' => 30.5, 'cut_direction' => 'upcut', 'tip_radius_mm' => 1.0 },
        { 'id' => 'vbit_90_12', 'number' => 13, 'name' => 'Pisau V 90° Ø12 mm (Chamfer/Lipat)', 'tool_type' => 'v_bit',
          'diameter_mm' => 12.7, 'flutes' => 2, 'v_angle_deg' => 90.0, 'pass_depth_mm' => 3.0,
          'stepover_pct' => 20.0, 'feed_rate_mm_min' => 1100.0, 'plunge_rate_mm_min' => 350.0, 'spindle_rpm' => 16000,
          'shank_diameter_mm' => 6.0, 'flute_length_mm' => 12.0, 'cut_direction' => 'straight', 'tip_radius_mm' => 0.0 },
        { 'id' => 'vbit_60_12', 'number' => 14, 'name' => 'Pisau V 60° Ø12 mm (Detail/Huruf)', 'tool_type' => 'v_bit',
          'diameter_mm' => 12.7, 'flutes' => 2, 'v_angle_deg' => 60.0, 'pass_depth_mm' => 2.5,
          'stepover_pct' => 18.0, 'feed_rate_mm_min' => 900.0, 'plunge_rate_mm_min' => 300.0, 'spindle_rpm' => 16000,
          'shank_diameter_mm' => 6.0, 'flute_length_mm' => 11.0, 'cut_direction' => 'straight', 'tip_radius_mm' => 0.0 },
        { 'id' => 'surfacing_25', 'number' => 15, 'name' => 'Pisau Rata Meja Ø25 mm', 'tool_type' => 'surfacing',
          'diameter_mm' => 25.4, 'flutes' => 3, 'v_angle_deg' => 0.0, 'pass_depth_mm' => 1.5,
          'stepover_pct' => 55.0, 'feed_rate_mm_min' => 2600.0, 'plunge_rate_mm_min' => 450.0, 'spindle_rpm' => 12000,
          'shank_diameter_mm' => 6.35, 'flute_length_mm' => 8.0, 'cut_direction' => 'straight', 'tip_radius_mm' => 0.0 },
        { 'id' => 'roundover_r3', 'number' => 16, 'name' => 'Pisau Profil Roundover R3 mm', 'tool_type' => 'roundover',
          'diameter_mm' => 12.7, 'flutes' => 2, 'v_angle_deg' => 0.0, 'pass_depth_mm' => 1.6,
          'stepover_pct' => 25.0, 'feed_rate_mm_min' => 950.0, 'plunge_rate_mm_min' => 280.0, 'spindle_rpm' => 16000,
          'shank_diameter_mm' => 6.35, 'flute_length_mm' => 12.7, 'cut_direction' => 'straight', 'tip_radius_mm' => 3.175 },
        { 'id' => 'keyhole_10', 'number' => 17, 'name' => 'Pisau Keyhole / T-Slot Ø10 mm', 'tool_type' => 'keyhole',
          'diameter_mm' => 10.0, 'flutes' => 2, 'v_angle_deg' => 0.0, 'pass_depth_mm' => 2.0,
          'stepover_pct' => 30.0, 'feed_rate_mm_min' => 750.0, 'plunge_rate_mm_min' => 220.0, 'spindle_rpm' => 14000,
          'shank_diameter_mm' => 6.35, 'flute_length_mm' => 12.0, 'cut_direction' => 'straight', 'tip_radius_mm' => 0.0 }
      ]
    end

    def fallback_materials
      [
        { 'id' => 'softwood', 'name' => 'Kayu Lunak (Pinus / Sengon)', 'feed_multiplier' => 1.0, 'pass_depth_multiplier' => 1.0, 'rpm_multiplier' => 1.0 },
        { 'id' => 'hardwood', 'name' => 'Kayu Keras (Jati / Mahoni / Sungkai)', 'feed_multiplier' => 0.72, 'pass_depth_multiplier' => 0.75, 'rpm_multiplier' => 0.95 },
        { 'id' => 'mdf', 'name' => 'Papan MDF / Tripleks', 'feed_multiplier' => 1.1, 'pass_depth_multiplier' => 1.0, 'rpm_multiplier' => 1.0 },
        { 'id' => 'acrylic', 'name' => 'Akrilik', 'feed_multiplier' => 0.65, 'pass_depth_multiplier' => 0.6, 'rpm_multiplier' => 0.6 },
        # rpm_multiplier 1.0 keeps compression bits at their 16000 rpm base.
        { 'id' => 'plywood_hpl', 'name' => 'Plywood / Multiplex + HPL', 'feed_multiplier' => 0.85, 'pass_depth_multiplier' => 0.8, 'rpm_multiplier' => 1.0 }
      ]
    end

    # Candidate data is isolated from the active model tool list. Numbers in
    # this file are proposals only and must never be assigned during load.
    def catalog
      JSON.parse(File.read(CATALOG_PATH, encoding: 'UTF-8'))
    rescue Errno::ENOENT, JSON::ParserError => error
      raise ArgumentError, "Katalog pisau tidak dapat dibaca: #{error.message}"
    end

    # Adds missing built-in bits to a saved library without touching custom entries.
    # New defaults get a free tool number so they cannot duplicate old T4/T5/T6.
    def merge_missing_defaults(tools)
      return fallback_tools unless tools.is_a?(Array) && !tools.empty?
      return tools if tools.length >= 99

      existing_ids = tools.filter_map { |t| t['id'].to_s if t.is_a?(Hash) }
      missing = fallback_tools.reject { |t| existing_ids.include?(t['id']) }
      return tools if missing.empty?

      used = tools.filter_map { |t| t['number'].to_i if t.is_a?(Hash) && t['number'] }.uniq
      additions = missing.filter_map do |base|
        number = base['number']
        if used.include?(number)
          number = (1..99).find { |n| !used.include?(n) && !missing.any? { |row| row['number'] == n } }
        end
        next unless number

        used << number
        base.merge('number' => number)
      end
      tools + additions
    end

    def load(model)
      defaults = begin
        Backend.run_sync({ 'operation' => 'default_tool_library' })
      rescue Backend::Error
        { 'tools' => fallback_tools, 'materials' => fallback_materials }
      end

      tools = merge_missing_defaults(defaults['tools'] || fallback_tools)
      tool_errors = []
      material = 'softwood'
      if model&.respond_to?(:get_attribute)
        saved_json = model.get_attribute(DICT, 'tools_json')
        if saved_json.is_a?(String) && !saved_json.empty?
          begin
            parsed = JSON.parse(saved_json)
            if parsed.is_a?(Array)
              tool_errors << { 'index' => nil, 'message' => 'Pustaka berisi 99 slot; default tambahan tidak dimasukkan.' } if parsed.length >= 99
              tool_errors << { 'index' => nil, 'message' => 'Pustaka tersimpan kosong; memakai default tanpa mengubah data.' } if parsed.empty?
              valid_rows = []
              seen_ids = []
              seen_numbers = []
              parsed.each_with_index do |row, idx|
                if valid_rows.length >= 99
                  tool_errors << { 'index' => idx, 'message' => 'Melebihi kapasitas 99; baris tersimpan tetap dipertahankan.' }
                  next
                end
                begin
                  candidate = validate_tools!([row], index_offset: idx).first
                  if seen_ids.include?(candidate['id'])
                    raise ArgumentError, 'ID pisau duplikat.'
                  end
                  if seen_numbers.include?(candidate['number'])
                    raise ArgumentError, 'Nomor T duplikat.'
                  end
                  seen_ids << candidate['id']
                  seen_numbers << candidate['number']
                  valid_rows << candidate
                rescue ArgumentError, TypeError => error
                  tool_errors << { 'index' => idx, 'message' => error.message }
                end
              end
              if valid_rows.any?
                tools = merge_missing_defaults(valid_rows)
                fallback_tools.each do |default|
                  next if valid_rows.any? { |row| row['id'] == default['id'] }
                  next unless valid_rows.any? { |row| row['number'] == default['number'] }

                  added = tools.find { |row| row['id'] == default['id'] }
                  status = added ? "tersedia di T#{added['number']}" : 'tidak ditambahkan karena slot penuh'
                  tool_errors << { 'index' => nil, 'message' => "Default #{default['id']} #{status}. Nomor pengguna dipertahankan." }
                end
              end
              tool_errors << { 'index' => nil, 'message' => 'Semua baris tersimpan tidak valid; pustaka tersimpan dibiarkan utuh.' } if valid_rows.empty? && !parsed.empty?
            else
              tool_errors << { 'index' => nil, 'message' => 'JSON pustaka harus berupa array; data tersimpan tidak diubah.' }
            end
          rescue JSON::ParserError => error
            tool_errors << { 'index' => nil, 'message' => "JSON pustaka rusak: #{error.message}; data tersimpan tidak diubah." }
          end
        end
        saved_mat = model.get_attribute(DICT, 'material')
        material = saved_mat if %w[softwood hardwood mdf acrylic plywood_hpl].include?(saved_mat)
        tool_errors << { 'index' => nil, 'message' => "Material '#{saved_mat}' tidak dikenal; memakai softwood." } if saved_mat.is_a?(String) && !saved_mat.empty? && !%w[softwood hardwood mdf acrylic plywood_hpl].include?(saved_mat)
      end
      tools = validate_tools!(tools)
      { 'tools' => tools, 'catalog' => catalog, 'tool_errors' => tool_errors, 'materials' => defaults['materials'] || fallback_materials, 'material' => material }
    end

    def save(model, tools:, material: 'softwood', manage_operation: true)
      raise ArgumentError, 'Buka model SketchUp terlebih dahulu.' unless model

      started = false
      valid_tools = validate_tools!(tools)
      mat = %w[softwood hardwood mdf acrylic plywood_hpl].include?(material.to_s) ? material.to_s : 'softwood'

      if manage_operation
        model.start_operation('Sket CNC: Simpan Pustaka Pisau', true)
        started = true
      end
      model.set_attribute(DICT, 'tools_json', JSON.generate(valid_tools))
      model.set_attribute(DICT, 'material', mat)
      model.commit_operation if manage_operation
      { 'tools' => valid_tools, 'material' => mat }
    rescue StandardError
      model.abort_operation if manage_operation && started && model.respond_to?(:abort_operation)
      raise
    end

    def finite_number(value, label)
      number = Float(value)
      raise ArgumentError, "#{label} harus angka finite." unless number.finite?

      number
    rescue ArgumentError, TypeError
      raise ArgumentError, "#{label} harus angka finite."
    end

    def integer_number(value, label)
      number = finite_number(value, label)
      raise ArgumentError, "#{label} harus bilangan bulat." unless number == number.to_i

      number.to_i
    end

    def max_drill_forstner_rpm(type, diameter_mm)
      return nil unless diameter_mm.is_a?(Numeric) && diameter_mm.finite? && diameter_mm > 0.0

      case type
      when 'drill'
        vc_limit = (1.68 * 60_000.0) / (Math::PI * diameter_mm)
        dia_limit = if diameter_mm >= 7.5
                      3800.0
                    elsif diameter_mm >= 4.5
                      4500.0
                    else
                      5500.0
                    end
        [vc_limit, dia_limit].min.floor.clamp(0, 5500)
      when 'forstner'
        vc_limit = (2.20 * 60_000.0) / (Math::PI * diameter_mm)
        vc_limit.floor.clamp(0, 2400)
      end
    end

    def validate_tools!(tools, index_offset: 0)
      raise ArgumentError, 'Daftar mata pisau harus berupa array.' unless tools.is_a?(Array) && !tools.empty?
      raise ArgumentError, 'Pustaka hanya dapat menyimpan maksimal 99 mata pisau.' if tools.length > 99

      normalized = tools.each_with_index.map do |t, idx|
        raise ArgumentError, 'Format mata pisau tidak valid.' unless t.is_a?(Hash)

        # JSON null is explicit nil: treat it exactly like a missing key.
        value = lambda do |key, default|
          t.key?(key) && !t[key].nil? ? t[key] : default
        end
        position = idx + index_offset + 1

        dia = finite_number(value.call('diameter_mm', 6.0), 'Diameter pisau')
        pass_d = finite_number(value.call('pass_depth_mm', 3.0), 'Kedalaman potong')
        feed = finite_number(value.call('feed_rate_mm_min', 1200.0), 'Kecepatan makan')
        plunge = finite_number(value.call('plunge_rate_mm_min', 400.0), 'Kecepatan plonge')
        shank = finite_number(value.call('shank_diameter_mm', [dia, 6.0].max), 'Diameter batang')
        flute = finite_number(value.call('flute_length_mm', (dia * 3.5).clamp(12.0, 45.0)), 'Panjang flute')
        raise ArgumentError, 'Diameter, batang, dan flute harus lebih dari 0.' if dia <= 0.0 || shank <= 0.0 || flute <= 0.0
        raise ArgumentError, 'Kedalaman dan kecepatan pisau harus lebih dari 0.' if pass_d <= 0.0 || feed <= 0.0 || plunge <= 0.0
        if pass_d > [dia * 1.5, flute].min || !feed.between?(1.0, 10_000.0) || !plunge.between?(1.0, [3_000.0, feed].min)
          raise ArgumentError, 'Setelan kedalaman per lapis, kecepatan makan, atau kecepatan turun mata pisau melewati batas.'
        end
        id = t['id'].to_s.strip
        type = t['tool_type'].to_s
        type = 'end_mill' if type.empty?
        raise ArgumentError, "Jenis pisau '#{type}' tidak dikenal." unless TOOL_TYPES.include?(type)
        number = integer_number(value.call('number', position), 'Nomor pisau')
        raise ArgumentError, 'Nomor pisau harus berada pada rentang T1-T99.' unless number.between?(1, 99)
        flutes = integer_number(value.call('flutes', 2), 'Jumlah flute')
        raise ArgumentError, 'Jumlah flute harus berada pada rentang 1-8.' unless flutes.between?(1, 8)
        angle = finite_number(value.call('v_angle_deg', { 'v_bit' => 90.0, 'tapered_ball' => 5.26 }.fetch(type, 0.0)), 'Sudut V')
        raise ArgumentError, 'Sudut V harus berada pada rentang 0-180 derajat.' unless angle.between?(0.0, 180.0)
        stepover = finite_number(value.call('stepover_pct', 40.0), 'Stepover')
        raise ArgumentError, 'Stepover harus berada pada rentang 5-100%.' unless stepover.between?(5.0, 100.0)
        max_rpm = max_drill_forstner_rpm(type, dia) || 30_000
        rpm = integer_number(value.call('spindle_rpm', [15_000, max_rpm].min), 'RPM spindle')
        unless rpm.between?(1000, max_rpm)
          raise ArgumentError, "RPM harus berada pada rentang 1000-#{max_rpm} untuk jenis pisau '#{type}'."
        end
        tip_radius = finite_number(value.call('tip_radius_mm', 0.0), 'Radius ujung')
        raise ArgumentError, 'Radius ujung melebihi radius alat.' unless tip_radius.between?(0.0, dia * 0.5)
        if (type == 'tapered_ball' && (tip_radius.zero? || !angle.positive? || angle >= 180)) ||
           (type == 'v_bit' && !angle.between?(15, 150))
          raise ArgumentError, 'Periksa sudut dan radius ujung mata pisau.'
        end
        direction = value.call('cut_direction', 'upcut').to_s
        raise ArgumentError, 'Arah potong tidak dikenal.' unless %w[upcut downcut compression straight].include?(direction)
        upcut_raw = value.call('upcut_length_mm', nil)
        upcut_len = upcut_raw.nil? ? nil : finite_number(upcut_raw, 'Panjang up-cut kompresi')
        if !upcut_len.nil? && (upcut_len <= 0.0 || upcut_len > flute)
          raise ArgumentError, 'Panjang up-cut kompresi harus lebih dari 0 dan tidak melebihi panjang flute.'
        end

        out = {
          'id' => id.empty? ? "tool_#{position}" : id,
          'number' => number,
          'name' => t['name'].to_s.strip.empty? ? "Pisau #{position}" : t['name'].to_s.strip,
          'tool_type' => type,
          'diameter_mm' => dia,
          'flutes' => flutes,
          'v_angle_deg' => angle,
          'pass_depth_mm' => pass_d,
          'stepover_pct' => stepover,
          'feed_rate_mm_min' => feed,
          'plunge_rate_mm_min' => plunge,
          'spindle_rpm' => rpm,
          'shank_diameter_mm' => shank,
          'flute_length_mm' => flute,
          'cut_direction' => direction,
          'tip_radius_mm' => tip_radius
        }
        out['upcut_length_mm'] = upcut_len unless upcut_len.nil?
        out
      end

      ids = normalized.map { |tool| tool['id'] }
      numbers = normalized.map { |tool| tool['number'] }
      raise ArgumentError, 'ID mata pisau harus unik.' unless ids.uniq.length == ids.length
      raise ArgumentError, 'Nomor mata pisau harus unik.' unless numbers.uniq.length == numbers.length

      normalized
    end
  end
end
