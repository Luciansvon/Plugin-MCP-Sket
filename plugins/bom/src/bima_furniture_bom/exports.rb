# frozen_string_literal: true

module BimaFurnitureBom
  module Exports
    module_function

    def csv(view, report)
      rows = case view
             when 'cutlist' then cutlist_rows(report)
             when 'finishes' then finish_rows(report)
             when 'shopping' then shopping_rows(report)
             when 'costs' then cost_rows(report)
             when 'quotation' then quotation_rows(report)
             else raise ArgumentError, 'Pilih dokumen BOM yang ingin diekspor.'
             end
      rows.map { |row| row.map { |value| cell(value) }.join(',') }.join("\r\n") + "\r\n"
    end

    def cutlist_rows(report)
      table = [%w[Kode Komponen Tag Material Tebal_mm Qty Jadi_X_mm Jadi_Y_mm Potong_X_mm Potong_Y_mm Serat
                  Edging_kiri_mm Edging_kanan_mm Edging_atas_mm Edging_bawah_mm Machining]]
      report.fetch('parts').each do |part|
        table << (part.values_at('code', 'name', 'tag', 'material', 'thickness', 'qty', 'x', 'y', 'cut_x', 'cut_y', 'grain') +
                  part.fetch('edges') + [part['note']])
      end
      table
    end

    def finish_rows(report)
      [%w[Kode Komponen Sisi Material Luas_m2]] +
        report.fetch('finishes').map { |row| row.values_at('code', 'name', 'side', 'material', 'area') }
    end

    def shopping_rows(report)
      [%w[Bahan Kebutuhan Satuan_kebutuhan Jumlah_beli Satuan_beli Harga_Rp Subtotal_Rp]] +
        report.fetch('shopping').map { |row| row.values_at('name', 'need', 'need_unit', 'buy', 'unit', 'price', 'subtotal') }
    end

    def cost_rows(report)
      costs = report.fetch('costs')
      raise ArgumentError, 'Lengkapi harga, upah, dan peringatan sebelum ekspor HPP.' if costs['hpp'].nil?

      [%w[Uraian Jumlah Satuan Tarif_Rp Subtotal_Rp],
       ['Total belanja', nil, nil, nil, costs['materials']]] +
        costs.fetch('labor_lines').map { |row| row.values_at('name', 'qty', 'unit', 'rate', 'subtotal') } +
        [['Total upah', nil, nil, nil, costs['labor']], ['HPP', nil, nil, nil, costs['hpp']]]
    end

    def quotation_rows(report)
      costs = report.fetch('costs')
      raise ArgumentError, 'Lengkapi harga, upah, dan peringatan sebelum ekspor penawaran.' if costs['hpp'].nil?

      rows = [
        %w[Uraian Nilai Keterangan],
        ['Model', report.fetch('model'), report.fetch('scope')],
        ['Total belanja bahan', costs['materials'], 'IDR'],
        ['Total upah produksi', costs['labor'], 'IDR'],
        ['HPP dasar', costs['hpp'], 'IDR'],
        ['Margin keuntungan (%)', costs.fetch('margin_pct', 0.0), '%'],
        ['Nilai keuntungan', costs.fetch('margin_amount', 0), 'IDR'],
        ['Biaya tambahan (ongkir/pasang)', costs.fetch('extra_cost', 0), 'IDR'],
        ['Total harga jual (Estimasi Penawaran)', costs.fetch('selling_price', costs['hpp']), 'IDR'],
        [],
        %w[Rincian_Bahan Jumlah_Beli Satuan Subtotal_Rp]
      ]
      report.fetch('shopping').each do |item|
        rows << [item['name'], item['buy'], item['unit'], item['subtotal']]
      end
      rows
    end

    def cell(value)
      return '' if value.nil?
      return value.to_s if value.is_a?(Integer)
      if value.is_a?(Numeric)
        return value.to_s if value.respond_to?(:finite?) && !value.finite?
        return '0' if value.zero?
        return format('%.6f', value).sub(/\.?0+\z/, '') if value.abs >= 1_000_000_000

        return format('%.10g', value)
      end

      text = value.to_s
      text = "'#{text}" if text.match?(/\A(?:[[:space:]]*[=+\-@]|[\t\r\n])/)
      '"' + text.gsub('"', '""') + '"'
    end
  end
end
