# frozen_string_literal: true

require_relative 'packing'

module BimaFurnitureBom
  module Calculator
    DEFAULTS = {
      'sheet_width' => 1220.0, 'sheet_length' => 2440.0, 'kerf' => 4.0,
      'edge_waste' => 10.0, 'glue_rate' => 0.3, 'auto_hardware' => true,
      'margin_pct' => 0.0, 'extra_cost' => 0.0
    }.freeze
    STOCK_LIMITS = {
      'sheet_width' => 50..20_000, 'sheet_length' => 50..20_000, 'kerf' => 0..25,
      'edge_waste' => 0..100, 'glue_rate' => 0..20,
      'margin_pct' => 0..500, 'extra_cost' => 0..1_000_000_000
    }.freeze
    LABOR = { 'cut' => ['Potong panel', 'part'], 'finish' => ['Tempel HPL', 'm²'],
              'install' => ['Pasang hardware', 'unit'] }.freeze
    module_function

    def calculate(scan, settings = {}, overrides = {})
      settings = normalize_settings(settings)
      warnings = scan.fetch('warnings').dup
      parts = group_parts(scan.fetch('parts'), overrides, warnings)
      cuttable = parts.select { |part| part['cut_x'] && part['cut_y'] }
      pack = { width: settings['sheet_width'], length: settings['sheet_length'], kerf: settings['kerf'] }
      shopping = []
      layouts = build_layouts(cuttable, pack, shopping, settings['prices'], warnings)
      finishes = build_finishes(cuttable, pack, shopping, settings['prices'], warnings)
      add_consumables(cuttable, finishes, settings, shopping)
      install_units = add_hardware(cuttable, scan, settings, shopping)
      costs = costing(cuttable, finishes, shopping, install_units, settings, warnings)
      report = {
        'schema_version' => 1, 'model' => scan.fetch('model'), 'scope' => scan.fetch('scope'),
        'parts' => parts, 'finishes' => finishes, 'shopping' => shopping, 'layouts' => layouts,
        'costs' => costs, 'warnings' => warnings.uniq, 'settings' => settings
      }
      joinery = scan.fetch('parts').filter_map do |part|
        if part['joinery']
          part.fetch('joinery').merge('id' => part.fetch('id'), 'name' => part.fetch('name'))
        end
      end
      report['joinery_parts'] = joinery unless joinery.empty?
      report
    end

    def normalize_settings(input)
      raise ArgumentError, 'Setelan BOM harus berupa objek.' unless input.is_a?(Hash)

      options = DEFAULTS.dup
      STOCK_LIMITS.each do |key, limit|
        options[key] = number(input[key], limit, key) if input.key?(key)
      end
      options['auto_hardware'] = input['auto_hardware'] != false
      %w[prices rates].each do |key|
        values = input.fetch(key, {})
        raise ArgumentError, "Setelan #{key} harus berupa objek." unless values.is_a?(Hash)

        options[key] = values.reject { |_, value| value.nil? || value == '' }
                             .transform_values { |value| number(value, 0..1_000_000_000, key).round }
      end
      options
    end

    def normalize_override(input)
      raise ArgumentError, 'Setelan part harus berupa objek.' unless input.is_a?(Hash)

      output = input.slice('material', 'grain', 'edges', 'faces', 'note', 'door', 'drawer')
      %w[door drawer].each { |flag| output[flag] = !!output[flag] if output.key?(flag) }
      if output.key?('edges')
        raw_edges = output['edges']
        raise ArgumentError, 'Edging harus diisi untuk empat sisi.' unless raw_edges.is_a?(Array) && raw_edges.length == 4

        output['edges'] = raw_edges.map { |edge| number(edge, 0..25, 'edging') }
      end
      if output.key?('faces')
        raise ArgumentError, 'Isi dua sisi finishing.' unless output['faces'].is_a?(Array) && output['faces'].length == 2

        output['faces'] = output['faces'].map { |value| value.to_s.strip[0, 120] }
      end
      if output.key?('grain') && !%w[x y none].include?(output['grain'])
        raise ArgumentError, 'Arah serat harus X, Y, atau bebas.'
      end

      %w[material note].each { |key| output[key] = output[key].to_s.strip[0, 120] if output.key?(key) }
      output.delete('material') if output['material'] == ''
      output
    end

    def number(value, limits, label)
      parsed = Float(value, exception: false)
      unless parsed&.finite? && limits.cover?(parsed)
        raise ArgumentError, "#{label} harus antara #{limits.begin} dan #{limits.end}."
      end

      parsed
    end

    def group_parts(parts, overrides, warnings)
      groups = {}
      parts.each do |raw|
        id = raw.fetch('id')
        part = raw.reject { |key, _| key == 'joinery' }.merge(normalize_override(overrides.fetch(id, {})))
        x, y = part.values_at('x', 'y')
        left, right, top, bottom = part.fetch('edges')
        cut_x, cut_y = [(x - left - right).round(3), (y - top - bottom).round(3)]
        if cut_x <= 0 || cut_y <= 0
          warnings << "#{part['name']}: edging menyisakan ukuran potong nol atau negatif."
          cut_x = cut_y = nil
        end
        part['cut_x'], part['cut_y'] = cut_x, cut_y
        key = part.reject { |field, _| field == 'id' }
        row = groups[key] ||= key.merge('code' => format('P-%03d', groups.length + 1), 'ids' => [], 'qty' => 0)
        row['ids'] << id
        row['qty'] += 1
      end
      groups.values
    end

    def build_layouts(parts, pack, shopping, prices, warnings)
      parts.group_by { |part| part.values_at('material', 'thickness') }.map do |(material, thickness), rows|
        id = "panel:#{material}:#{format_mm(thickness)}"
        name = "#{material} #{format_mm(thickness)} mm"
        layout = Packing.pack(rows, **pack)
        warn_unplaced(name, layout, warnings)
        shopping << item(id, name, rows.sum { |part| area(part) }, 'm²', layout['sheets'].length, 'lembar', prices)
        layout.merge('id' => id, 'name' => name, 'width' => pack[:width], 'length' => pack[:length])
      end
    end

    def build_finishes(parts, pack, shopping, prices, warnings)
      finishes = parts.flat_map do |part|
        part.fetch('faces').each_with_index.filter_map do |material, index|
          next if material.empty?

          { 'code' => part['code'], 'name' => part['name'], 'side' => index.zero? ? 'Depan' : 'Belakang',
            'material' => material, 'area' => area(part), 'part' => part }
        end
      end
      finishes.group_by { |line| line['material'] }.each do |material, rows|
        layout = Packing.pack(rows.map { |line| line.fetch('part') }, **pack)
        warn_unplaced(material, layout, warnings)
        shopping << item("hpl:#{material}", material, rows.sum { |line| line['area'] }, 'm²',
                         layout['sheets'].length, 'lembar', prices)
      end
      finishes.map { |line| line.reject { |key, _| key == 'part' } }
    end

    def add_consumables(parts, finishes, settings, shopping)
      edging = Hash.new(0.0)
      parts.each do |part|
        part.fetch('edges').each_with_index do |thickness, index|
          next unless thickness.positive?

          length = index < 2 ? part['cut_y'] : part['cut_x']
          edging[thickness] += length * part['qty'] / 1000.0
        end
      end
      prices = settings['prices']
      edging.sort.each do |thickness, meters|
        need = meters * (1 + settings['edge_waste'] / 100.0)
        mm = format_mm(thickness)
        shopping << item("edge:#{mm}", "Edging #{mm} mm", need, 'm', need.round(8).ceil, 'm', prices)
      end
      glue = finishes.sum { |line| line['area'] } * settings['glue_rate']
      shopping << item('glue', 'Lem HPL', glue, 'L', glue.round(8).ceil, 'kaleng 1 L', prices) if glue.positive?
    end

    def add_hardware(parts, scan, settings, shopping)
      actual = scan.fetch('hardware')
      doors = parts.select { |part| part['door'] == true }
      door_count = doors.sum { |part| part['qty'] }
      raw_drawer_parts = scan.fetch('parts', []).count { |part| part['drawer'] == true }
      container_drawers = scan.key?('drawers') ? [scan['drawers'].to_i - raw_drawer_parts, 0].max : 0
      drawer_count = container_drawers + parts.select { |part| part['drawer'] == true }.sum { |part| part['qty'] }
      inferred = if settings['auto_hardware']
                   {
                     'hinge' => doors.sum { |part| part['qty'] * ([part['x'], part['y']].max > 1200 ? 3 : 2) },
                     'handle' => door_count + drawer_count,
                     'drawer_slide' => drawer_count
                   }
                 else
                   {}
                 end
      {
        'hinge' => ['Engsel', 'pcs'],
        'handle' => ['Handle', 'pcs'],
        'drawer_slide' => ['Rel laci (pasang)', 'pasang']
      }.each do |key, (name, unit)|
        qty = [actual.fetch(key, 0), inferred.fetch(key, 0)].max
        shopping << item(key, name, qty, unit, qty, unit, settings['prices']) if qty.positive?
      end
      door_count + drawer_count
    end

    def costing(parts, finishes, shopping, install_units, settings, warnings)
      rates = settings.fetch('rates', {})
      labor_quantities = { 'cut' => parts.sum { |part| part['qty'] },
                           'finish' => finishes.sum { |line| line['area'] }, 'install' => install_units }
      labor_lines = LABOR.filter_map do |key, (name, unit)|
        qty = labor_quantities.fetch(key)
        next unless qty.positive?

        rate = rates[key]
        { 'id' => key, 'name' => name, 'qty' => qty, 'unit' => unit, 'rate' => rate,
          'subtotal' => rate && (rate * qty).round }
      end
      missing_materials = shopping.select { |line| line['price'].nil? && line['buy'].positive? }.map { |line| line['name'] }
      missing_labor = labor_lines.select { |line| line['rate'].nil? }.map { |line| line['name'] }
      materials = shopping.sum { |line| line['subtotal'] || 0 } if missing_materials.empty?
      labor = labor_lines.sum { |line| line['subtotal'] || 0 } if missing_labor.empty?
      hpp = materials + labor if materials && labor && warnings.empty? && shopping.any?
      margin_pct = settings.fetch('margin_pct', 0.0).to_f
      extra_cost = settings.fetch('extra_cost', 0.0).to_f.round
      margin_amount = hpp ? (hpp * (margin_pct / 100.0)).round : nil
      selling_price = hpp ? (hpp + margin_amount + extra_cost) : nil
      { 'materials' => materials, 'labor' => labor, 'hpp' => hpp,
        'margin_pct' => margin_pct, 'margin_amount' => margin_amount,
        'extra_cost' => extra_cost, 'selling_price' => selling_price,
        'missing' => missing_materials + missing_labor, 'labor_lines' => labor_lines }
    end

    def summarize(report)
      {
        'schema_version' => report.fetch('schema_version'),
        'model' => report.fetch('model'),
        'scope' => report.fetch('scope'),
        'part_count' => report.fetch('parts').length,
        'total_qty' => report.fetch('parts').sum { |part| part.fetch('qty') },
        'parts' => report.fetch('parts').map do |part|
          part.slice('code', 'name', 'material', 'thickness', 'cut_x', 'cut_y', 'qty', 'grain')
        end,
        'shopping' => report.fetch('shopping'),
        'layout_summary' => report.fetch('layouts').map do |layout|
          {
            'id' => layout['id'],
            'name' => layout['name'],
            'sheet_count' => layout['sheets'].length,
            'efficiency_pct' => layout['efficiency_pct'],
            'waste_pct' => layout['waste_pct'],
            'unplaced' => layout['unplaced']
          }
        end,
        'costs' => report.fetch('costs'),
        'warnings' => report.fetch('warnings'),
        'settings' => report.fetch('settings')
      }
    end

    def item(id, name, need, need_unit, buy, unit, prices)
      price = prices[id]
      { 'id' => id, 'name' => name, 'need' => need, 'need_unit' => need_unit, 'buy' => buy,
        'unit' => unit, 'price' => price, 'subtotal' => price && price * buy }
    end

    def area(part)
      part['cut_x'] * part['cut_y'] * part['qty'] / 1_000_000.0
    end

    def format_mm(number)
      format('%g', number)
    end

    def warn_unplaced(name, layout, warnings)
      codes = layout.fetch('unplaced')
      warnings << "#{name}: #{codes.uniq.join(', ')} tidak muat di lembar dengan arah serat saat ini." unless codes.empty?
    end
  end
end
