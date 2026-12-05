# frozen_string_literal: true

module BimaFurnitureBom
  module Packing
    module_function

    def pack(parts, width:, length:, kerf:)
      pieces = parts.flat_map do |part|
        Array.new(part.fetch('qty')) { part }
      end
      pieces.sort_by! { |part| [-orientations(part).map(&:last).max, -part['cut_x'] * part['cut_y'], part['code']] }
      sheets = []
      unplaced = []

      pieces.each do |part|
        options = orientations(part).select { |w, h| w <= width && h <= length }
        if options.empty?
          unplaced << part.fetch('code')
          next
        end

        sheet, shelf, dims = existing_shelf(sheets, options, width)
        unless shelf
          sheet = sheets.find { |candidate| options.any? { |_, h| candidate[:used] + h <= length } }
          unless sheet
            sheet = { used: 0.0, shelves: [], 'pieces' => [] }
            sheets << sheet
          end
          dims = options.select { |_, h| sheet[:used] + h <= length }.min_by { |w, h| [h, w] }
          shelf = { y: sheet[:used], used: 0.0, height: dims.last }
          sheet[:shelves] << shelf
          sheet[:used] += dims.last + kerf
        end

        w, h = dims
        sheet['pieces'] << {
          'code' => part['code'], 'x' => shelf[:used], 'y' => shelf[:y], 'w' => w, 'h' => h
        }
        shelf[:used] += w + kerf
      end

      sheet_area = width.to_f * length.to_f
      formatted_sheets = sheets.map do |sheet|
        used_area = sheet['pieces'].sum { |piece| piece['w'].to_f * piece['h'].to_f }
        eff = sheet_area.positive? ? ((used_area / sheet_area) * 100.0).round(1) : 0.0
        { 'pieces' => sheet['pieces'], 'efficiency_pct' => eff, 'waste_pct' => (100.0 - eff).round(1) }
      end
      avg_eff = if formatted_sheets.any?
                  (formatted_sheets.sum { |s| s['efficiency_pct'] } / formatted_sheets.length).round(1)
                else
                  0.0
                end
      {
        'sheets' => formatted_sheets,
        'unplaced' => unplaced,
        'efficiency_pct' => avg_eff,
        'waste_pct' => (100.0 - avg_eff).round(1)
      }
    end

    def existing_shelf(sheets, options, width)
      sheets.each do |sheet|
        sheet[:shelves].each do |shelf|
          dims = options.select { |w, h| shelf[:used] + w <= width && h <= shelf[:height] }
                        .min_by { |w, h| [w, h] }
          return [sheet, shelf, dims] if dims
        end
      end
      [nil, nil, nil]
    end

    def orientations(part)
      x, y = part.values_at('cut_x', 'cut_y')
      case part.fetch('grain')
      when 'x' then [[y, x]]
      when 'y' then [[x, y]]
      else [[x, y], [y, x]].uniq
      end
    end
  end
end
