# frozen_string_literal: true

require 'base64'
require 'csv'
require 'fileutils'
require 'tempfile'

module Luciansvon
  module StressTest
    # Exports structured FEA simulation reports (.pdf, .html, .csv) with embedded
    # 3D WebGL2 contour snapshots, multi-part breakdown tables, illustrative fracture
    # notices, and lifetime estimates using atomic disk writes and zero external gems.
    module ReportStore
      FORMAT_FILTERS = {
        'pdf' => ['pdf', 'Laporan PDF (*.pdf)|*.pdf||'],
        'html' => ['html', 'Dokumen Web Siap Cetak (*.html)|*.html||'],
        'csv' => ['csv', 'Tabel Data CSV (*.csv)|*.csv||']
      }.freeze unless const_defined?(:FORMAT_FILTERS, false)

      PAGE_W = 595.0 unless const_defined?(:PAGE_W, false)
      PAGE_H = 842.0 unless const_defined?(:PAGE_H, false)
      FRACTURE_DISCLAIMER = 'Ilustrasi retak: garis retak pada visual adalah penanda zona gagal/kritis, bukan retak fisik aktual.'
      LIFETIME_DISCLAIMER = 'Estimasi umur pakai: perkiraan teknis berbasis rasio tegangan, rayapan, dan beban siklik (bukan garansi fisik).'

      module_function

      def export(payload:, path: nil)
        data = normalize_payload(payload)
        fmt = data['format']
        ext, filter = FORMAT_FILTERS.fetch(fmt, FORMAT_FILTERS['pdf'])
        slug = sanitize_slug(data['part_name'])
        suggested = "laporan_stresstest_#{slug}.#{ext}"

        dest_path = path
        if dest_path.nil?
          return { ok: false, message: 'Dialog simpan SketchUp tidak tersedia.' } unless defined?(UI) && UI.respond_to?(:savepanel)

          dest_path = UI.savepanel('Simpan Laporan Simulasi StressTest', default_dir, suggested, filter)
        end

        return { ok: true, cancelled: true, message: 'Ekspor laporan dibatalkan.' } if dest_path.nil? || dest_path.to_s.strip.empty?

        chosen_ext = File.extname(dest_path).delete('.').downcase
        ext = %w[pdf html csv].include?(chosen_ext) ? chosen_ext : ext
        dest_path = "#{dest_path}.#{ext}" if File.extname(dest_path).empty?

        content_bytes = case ext
                        when 'html'
                          build_html(data).encode('UTF-8').b
                        when 'csv'
                          build_csv(data).encode('UTF-8').b
                        else
                          build_pdf(data)
                        end

        FileUtils.mkdir_p(File.dirname(dest_path))
        write_atomically(dest_path, content_bytes)

        {
          ok: true,
          cancelled: false,
          path: dest_path,
          format: ext,
          bytes: content_bytes.bytesize,
          message: "Laporan #{ext.upcase} (#{format_size(content_bytes.bytesize)}) berhasil disimpan."
        }
      rescue StandardError => e
        { ok: false, message: "Gagal membuat laporan: #{e.message}" }
      end

      def normalize_payload(raw)
        h = raw.is_a?(Hash) ? raw : {}
        fmt = (h['format'] || h[:format] || 'pdf').to_s.strip.downcase
        fmt = 'pdf' unless FORMAT_FILTERS.key?(fmt)

        dims = h['dimensions_mm'] || h[:dimensions_mm] || {}
        mat = h['material'] || h[:material] || {}
        summary = h['summary'] || h[:summary] || {}
        default_mat_name = (mat['name'] || mat[:name] || 'Material standar').to_s

        parts_summary = normalize_parts_summary(h['parts_summary'] || h[:parts_summary], default_mat_name)
        fracture = normalize_fracture(h['fracture'] || h[:fracture])
        lifetime = normalize_lifetime(h['lifetime'] || h[:lifetime])

        force_n = (h['force_n'] || h[:force_n] || 0.0).to_f
        force_kg = (force_n / 9.80665)

        {
          'format' => fmt,
          'generated_at' => Time.now.strftime('%d-%m-%Y %H:%M'),
          'part_name' => (h['part_name'] || h[:part_name] || 'Komponen').to_s,
          'source' => (h['source'] || h[:source] || 'sketchup').to_s,
          'dimensions_mm' => {
            'panjang' => dims['panjang'] || dims[:panjang] || 0.0,
            'lebar' => dims['lebar'] || dims[:lebar] || 0.0,
            'tebal' => dims['tebal'] || dims[:tebal] || 0.0
          },
          'material' => {
            'name' => default_mat_name,
            'category' => (mat['category'] || mat[:category] || '').to_s,
            'grain_direction' => (mat['grain_direction'] || mat[:grain_direction] || '').to_s,
            'model_type' => (mat['model_type'] || mat[:model_type] || 'isotropic').to_s,
            'safety_criterion' => (mat['safety_criterion'] || mat[:safety_criterion] || 'bending_strength').to_s,
            'elastic_modulus_mpa' => (mat['elastic_modulus_mpa'] || mat[:elastic_modulus_mpa] || 0.0).to_f,
            'poisson_ratio' => (mat['poisson_ratio'] || mat[:poisson_ratio] || 0.0).to_f,
            'shear_modulus_mpa' => (mat['shear_modulus_mpa'] || mat[:shear_modulus_mpa] || 0.0).to_f,
            'bending_strength_mpa' => (mat['bending_strength_mpa'] || mat[:bending_strength_mpa] || summary['safety_factor_limit_mpa'] || 0.0).to_f,
            'yield_strength_mpa' => (mat['yield_strength_mpa'] || mat[:yield_strength_mpa] || mat['bending_strength_mpa'] || mat[:bending_strength_mpa] || 0.0).to_f,
            'ultimate_strength_mpa' => (mat['ultimate_strength_mpa'] || mat[:ultimate_strength_mpa] || mat['bending_strength_mpa'] || mat[:bending_strength_mpa] || 0.0).to_f,
            'density_kg_m3' => (mat['density_kg_m3'] || mat[:density_kg_m3] || 0.0).to_f,
            'source' => (mat['source'] || mat[:source] || '').to_s,
            'builtin' => mat.key?('builtin') ? !!mat['builtin'] : (mat.key?(:builtin) ? !!mat[:builtin] : true)
          },
          'support_label' => (h['support_label'] || h[:support_label] || '-').to_s,
          'load_label' => (h['load_label'] || h[:load_label] || '-').to_s,
          'force_n' => force_n,
          'force_kg' => force_kg,
          'load_direction' => (h['load_direction'] || h[:load_direction] || '-Z').to_s,
          'gravity_enabled' => h.key?('gravity_enabled') ? !!h['gravity_enabled'] : (h.key?(:gravity_enabled) ? !!h[:gravity_enabled] : false),
          'summary' => {
            'max_von_mises_mpa' => (summary['max_von_mises_mpa'] || summary[:max_von_mises_mpa] || 0.0).to_f,
            'max_displacement_mm' => (summary['max_displacement_mm'] || summary[:max_displacement_mm] || 0.0).to_f,
            'min_displacement_z_mm' => (summary['min_displacement_z_mm'] || summary[:min_displacement_z_mm] || 0.0).to_f,
            'min_safety_factor' => (summary['min_safety_factor'] || summary[:min_safety_factor] || 0.0).to_f,
            'safety_factor_limit_mpa' => (summary['safety_factor_limit_mpa'] || summary[:safety_factor_limit_mpa] || 0.0).to_f,
            'status_aman' => (summary['status_aman'] || summary[:status_aman] || 'AMAN').to_s,
            'nominal_safety_factor' => summary['nominal_safety_factor'] || summary[:nominal_safety_factor],
            'buckling_factor' => summary['buckling_factor'] || summary[:buckling_factor],
            'min_joint_safety_factor' => summary['min_joint_safety_factor'] || summary[:min_joint_safety_factor]
          },
          'equilibrium_error_percent' => (h['equilibrium_error_percent'] || h[:equilibrium_error_percent] || 0.0).to_f,
          'image_jpeg_b64' => (h['image_jpeg_b64'] || h[:image_jpeg_b64] || '').to_s,
          'parts_summary' => parts_summary,
          'fracture' => fracture,
          'lifetime' => lifetime,
          'warnings' => Array(h['warnings'] || h[:warnings]).map(&:to_s).reject(&:empty?),
          'joint_warnings' => Array(h['joint_warnings'] || h[:joint_warnings]).map(&:to_s).reject(&:empty?)
        }
      end

      def build_pdf(data)
        jpeg_bytes = decode_jpeg(data['image_jpeg_b64'])
        jpeg_info = jpeg_bytes ? extract_jpeg_info(jpeg_bytes) : nil

        s = data['summary']
        dims = data['dimensions_mm']
        mat = data['material']
        parts_summary = data['parts_summary'] || []
        fracture = data['fracture']
        lifetime = data['lifetime']
        frac_active = fracture_active?(fracture)
        has_extras = !parts_summary.empty? || frac_active || !lifetime.nil?

        sf_val = s['min_safety_factor'].to_f
        is_kritis = s['status_aman'] == 'KRITIS' || sf_val < 1.0
        is_caution = !is_kritis && sf_val < 1.5
        is_aman = !is_kritis
        conclusion = recommendation_text(s, is_aman)

        cmds = []
        # Header banner
        cmds << '0.11 0.37 0.84 rg 0 778 595 64 re f'
        cmds << pdf_text(38, 814, 'LAPORAN ANALISIS KEKUATAN KOMPONEN', size: 15, bold: true, rgb: [1, 1, 1])
        cmds << pdf_text(38, 794, "StressTest Studio · #{data['part_name']} · #{data['generated_at']}", size: 9.5, rgb: [0.85, 0.92, 1.0])

        # Status + KPI summary card (Merah < 1.0, Kuning 1.0..1.5, Hijau >= 1.5)
        if is_kritis
          cmds << '1.00 0.95 0.95 rg 38 696 519 66 re f'
          cmds << '0.86 0.15 0.15 RG 1 w 38 696 519 66 re S'
          cmds << pdf_text(52, 740, "STATUS: KRITIS (Faktor Keamanan #{format('%.2f', sf_val)}x)", size: 12, bold: true, rgb: [0.72, 0.11, 0.11])
        elsif is_caution
          cmds << '1.00 0.98 0.90 rg 38 696 519 66 re f'
          cmds << '0.85 0.58 0.05 RG 1 w 38 696 519 66 re S'
          cmds << pdf_text(52, 740, "STATUS: HATI-HATI (Faktor Keamanan #{format('%.2f', sf_val)}x)", size: 12, bold: true, rgb: [0.64, 0.38, 0.02])
        else
          cmds << '0.93 0.99 0.96 rg 38 696 519 66 re f'
          cmds << '0.06 0.65 0.45 RG 1 w 38 696 519 66 re S'
          cmds << pdf_text(52, 740, "STATUS: AMAN (Faktor Keamanan #{format('%.2f', sf_val)}x)", size: 12, bold: true, rgb: [0.02, 0.38, 0.27])
        end

        cmds << pdf_text(52, 714, "Tegangan Maksimum: #{format('%.2f', s['max_von_mises_mpa'])} MPa (Batas #{format('%.0f', s['safety_factor_limit_mpa'])} MPa)", size: 10, bold: true, rgb: [0.08, 0.12, 0.20])
        cmds << pdf_text(340, 714, "Lendutan Maksimum: #{format('%.2f', s['max_displacement_mm'])} mm", size: 10, bold: true, rgb: [0.08, 0.12, 0.20])

        # Embedded 3D viewport capture (scaled neatly when extra sections exist)
        cursor_y = 678.0
        if jpeg_info && jpeg_info[:width].positive? && jpeg_info[:height].positive?
          box_w = 519.0
          box_h = if !has_extras
                    265.0
                  elsif !parts_summary.empty? && parts_summary.length <= 6
                    150.0
                  else
                    190.0
                  end
          aspect = jpeg_info[:width].to_f / jpeg_info[:height].to_f
          draw_w = box_w
          draw_h = draw_w / aspect
          if draw_h > box_h
            draw_h = box_h
            draw_w = draw_h * aspect
          end
          img_x = 38.0 + (box_w - draw_w) * 0.5
          img_y = cursor_y - draw_h
          cmds << "0.97 0.98 0.99 rg 38 #{img_y.round(2)} 519 #{draw_h.round(2)} re f"
          cmds << format("q %.2f 0 0 %.2f %.2f %.2f cm /Im1 Do Q", draw_w, draw_h, img_x, img_y)
          cmds << "0.82 0.86 0.91 RG 0.8 w 38 #{img_y.round(2)} 519 #{draw_h.round(2)} re S"
          cursor_y = img_y - 16.0
        end

        # Specification rows
        cmds << pdf_text(38, cursor_y, 'Ringkasan Parameter Model & Pengujian', size: 11.2, bold: true, rgb: [0.08, 0.12, 0.20])
        cursor_y -= 9.0

        mat_tag = mat['builtin'] ? '' : ' (Pustaka Pribadi)'
        mat_source = mat['source'].to_s.strip
        load_str = "#{format_num(data['force_kg'])} kg (#{format_num(data['force_n'])} N) arah #{data['load_direction']} pada #{data['load_label']}"
        weak_part = parts_summary.min_by { |p| p['min_safety_factor'].to_f }
        model_label = constitutive_model_label(mat, parts_summary)

        rows = [
          ['Nama Komponen / Sumber', "#{data['part_name']} (#{data['source'] == 'stl' ? 'Berkas STL' : 'Model SketchUp'})"],
          ['Dimensi (P x L x T)', "#{format_num(dims['panjang'])} x #{format_num(dims['lebar'])} x #{format_num(dims['tebal'])} mm"],
          ['Material Terpilih', "#{mat['name']}#{mat_tag} (E = #{format('%.0f', mat['elastic_modulus_mpa'])} MPa, Batas = #{format('%.0f', s['safety_factor_limit_mpa'])} MPa)"],
          ['Model Konstitutif', model_label],
          ['Lokasi Tumpuan', data['support_label']],
          ['Beban & Arah Kerja', load_str],
          ['Berat Sendiri (Gravitasi)', data['gravity_enabled'] ? 'Aktif (beban gravitasi struktur dihitung)' : 'Nonaktif'],
          ['Akurasi Kesetimbangan Gaya', "Selisih reaksi #{format('%.2f', data['equilibrium_error_percent'])}%"]
        ]
        if weak_part && parts_summary.length > 1
          grain_note = weak_part['grain_axis_used'].to_s.empty? ? '' : ", serat #{weak_part['grain_axis_used']}"
          rows << ['Bagian Paling Kritis', "#{weak_part['name']} (#{weak_part['material_name']}#{grain_note}, SF #{format('%.2f', weak_part['min_safety_factor'])}x)"]
        end
        rows << ['Faktor Tekuk Elastis', "#{format('%.2f', s['buckling_factor'])}x"] unless s['buckling_factor'].nil?
        rows << ['Faktor Keamanan Sambungan', "#{format('%.2f', s['min_joint_safety_factor'])}x"] unless s['min_joint_safety_factor'].nil?
        rows << ['Sumber Data Bahan', mat_source] unless mat_source.empty?

        if frac_active
          rows << ['Ilustrasi Retak & Patah', fracture_headline(fracture, data['force_kg'])]
          rows << ['Keterangan Retak', fracture['note']]
        end

        if lifetime
          rows << ['Estimasi Umur Pakai', lifetime_metrics_line(lifetime)]
          rows << ['Catatan Umur Pakai', lifetime['note']]
        end

        combined_warnings = (data['warnings'] + data['joint_warnings']).uniq
        rows << ['Peringatan Teknis', combined_warnings.first] unless combined_warnings.empty?

        row_h = has_extras ? 19.0 : 22.0
        row_step = has_extras ? 20.5 : 24.0
        rows.each_with_index do |(k, v), idx|
          row_top = cursor_y - idx * row_step
          row_bottom = row_top - row_h
          fill = idx.even? ? '0.96 0.97 0.99' : '1.00 1.00 1.00'
          cmds << "#{fill} rg 38 #{row_bottom.round(2)} 519 #{row_h.round(1)} re f"
          cmds << "0.88 0.91 0.95 RG 0.5 w 38 #{row_bottom.round(2)} 519 #{row_h.round(1)} re S"
          cmds << pdf_text(48, row_bottom + (row_h * 0.30), k, size: 8.8, bold: true, rgb: [0.25, 0.32, 0.42])
          cmds << pdf_text(200, row_bottom + (row_h * 0.30), truncate_text(v, 72), size: 8.6, rgb: [0.08, 0.12, 0.20])
        end

        cursor_y = cursor_y - rows.length * row_step - 14.0

        extra_pages = []
        unless parts_summary.empty?
          table_h = 16.0 + 21.0 + parts_summary.length * 18.0
          min_y_before_note = 110.0
          if parts_summary.length <= 6 && (cursor_y - table_h) >= min_y_before_note
            cursor_y = render_parts_table_pdf(cmds, cursor_y, parts_summary) - 18.0
          else
            extra_pages = build_parts_continuation_pages(data, parts_summary)
          end
        end

        note_y = [cursor_y, 74.0].max
        cmds << "0.95 0.97 1.00 rg 38 #{(note_y - 34).round(2)} 519 46 re f"
        cmds << "0.75 0.84 0.96 RG 0.7 w 38 #{(note_y - 34).round(2)} 519 46 re S"
        cmds << pdf_text(48, note_y - 4, 'Kesimpulan Praktis:', size: 9.5, bold: true, rgb: [0.11, 0.30, 0.65])
        cmds << pdf_text(48, note_y - 20, truncate_text(conclusion, 102), size: 8.8, rgb: [0.10, 0.15, 0.24])

        total_pages = 1 + extra_pages.length
        footer_suffix = total_pages > 1 ? " · Hal. 1/#{total_pages}" : ''
        cmds << pdf_text(38, 28, "Dihasilkan oleh StressTest Studio (Gmsh + CalculiX FEA 3D)#{footer_suffix}", size: 8.0, rgb: [0.45, 0.52, 0.60])

        extra_pages.each_with_index do |page_cmds, p_idx|
          page_cmds << pdf_text(38, 28, "Dihasilkan oleh StressTest Studio (Gmsh + CalculiX FEA 3D) · Hal. #{p_idx + 2}/#{total_pages}", size: 8.0, rgb: [0.45, 0.52, 0.60])
        end

        page_streams = ([cmds] + extra_pages).map { |list| list.join("\n").b }
        assemble_pdf_document(page_streams, jpeg_bytes, jpeg_info)
      end

      def assemble_pdf_document(stream_or_streams, jpeg_bytes, jpeg_info)
        page_streams = stream_or_streams.is_a?(Array) ? stream_or_streams : [stream_or_streams]

        # Object IDs:
        # 1: Catalog
        # 2: Pages
        # 3: Font /F1 (Helvetica)
        # 4: Font /F2 (Helvetica-Bold)
        # 5: (optional) Image /Im1
        # Then pairs of (stream_obj, page_obj) for each page.
        has_img = !!(jpeg_info && jpeg_bytes)
        img_obj_id = has_img ? 5 : nil
        next_id = has_img ? 6 : 5

        page_records = page_streams.each_with_index.map do |stream_bytes, idx|
          stream_id = next_id
          page_id = next_id + 1
          next_id += 2
          { idx: idx, stream_id: stream_id, page_id: page_id, stream_bytes: stream_bytes }
        end

        kids_refs = page_records.map { |rec| "#{rec[:page_id]} 0 R" }.join(' ')

        objects = []
        objects << '<< /Type /Catalog /Pages 2 0 R >>'.b
        objects << "<< /Type /Pages /Kids [#{kids_refs}] /Count #{page_records.length} >>".b
        objects << '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>'.b
        objects << '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>'.b

        if has_img
          cs = jpeg_info[:components] == 1 ? '/DeviceGray' : '/DeviceRGB'
          objects << "<< /Type /XObject /Subtype /Image /Width #{jpeg_info[:width]} /Height #{jpeg_info[:height]} /ColorSpace #{cs} /BitsPerComponent 8 /Filter /DCTDecode /Length #{jpeg_bytes.bytesize} >>\nstream\n".b + jpeg_bytes + "\nendstream".b
        end

        page_records.each do |rec|
          xobj_ref = (has_img && rec[:idx].zero?) ? " /XObject << /Im1 #{img_obj_id} 0 R >>" : ''
          resources = "<< /Font << /F1 3 0 R /F2 4 0 R >>#{xobj_ref} >>"
          sb = rec[:stream_bytes]
          objects << "<< /Length #{sb.bytesize} >>\nstream\n".b + sb + "\nendstream".b
          objects << "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 #{PAGE_W.to_i} #{PAGE_H.to_i}] /Resources #{resources} /Contents #{rec[:stream_id]} 0 R >>".b
        end

        out = +"%PDF-1.4\n%\xE2\xE3\xCF\xD3\n".b
        offsets = [0]
        objects.each_with_index do |body, i|
          offsets << out.bytesize
          out << "#{i + 1} 0 obj\n".b
          out << body
          out << "\nendobj\n".b
        end

        xref_pos = out.bytesize
        out << "xref\n0 #{objects.length + 1}\n0000000000 65535 f \n".b
        offsets[1..].each { |off| out << format("%010d 00000 n \n", off).b }
        out << "trailer\n<< /Size #{objects.length + 1} /Root 1 0 R >>\nstartxref\n#{xref_pos}\n%%EOF\n".b
        out
      end

      def build_html(data)
        s = data['summary']
        dims = data['dimensions_mm']
        mat = data['material']
        parts_summary = data['parts_summary'] || []
        fracture = data['fracture']
        lifetime = data['lifetime']
        sf_val = s['min_safety_factor'].to_f
        is_kritis = s['status_aman'] == 'KRITIS' || sf_val < 1.0
        is_caution = !is_kritis && sf_val < 1.5
        is_aman = !is_kritis
        img_tag = data['image_jpeg_b64'].empty? ? '' : "<img src=\"data:image/jpeg;base64,#{data['image_jpeg_b64']}\" alt=\"Visualisasi Simulasi 3D\">"
        badge_cls = is_kritis ? 'kritis' : (is_caution ? 'caution' : 'aman')
        status_label = is_kritis ? 'KRITIS' : (is_caution ? 'HATI-HATI' : 'AMAN')
        conclusion = escape_html(recommendation_text(s, is_aman))

        extra_spec_rows = +''
        mat_tag = mat['builtin'] ? '' : ' <span class="pill">Pustaka Pribadi</span>'
        model_label = constitutive_model_label(mat, parts_summary)
        mat_src_row = mat['source'].to_s.strip.empty? ? '' : "<tr><th>Sumber Data Bahan</th><td>#{escape_html(mat['source'])} (Model: #{escape_html(model_label)})</td></tr>"
        extra_spec_rows << "<tr><th>Model Konstitutif</th><td>#{escape_html(model_label)}</td></tr>"
        extra_spec_rows << "<tr><th>Berat Sendiri (Gravitasi)</th><td>#{data['gravity_enabled'] ? 'Aktif (beban gravitasi struktur dihitung)' : 'Nonaktif'}</td></tr>"
        unless s['buckling_factor'].nil?
          extra_spec_rows << "<tr><th>Faktor Tekuk Elastis</th><td>#{format('%.2f', s['buckling_factor'])}x</td></tr>"
        end
        unless s['min_joint_safety_factor'].nil?
          extra_spec_rows << "<tr><th>Faktor Keamanan Sambungan</th><td>#{format('%.2f', s['min_joint_safety_factor'])}x</td></tr>"
        end
        weak_part = parts_summary.min_by { |p| p['min_safety_factor'].to_f }
        if weak_part && parts_summary.length > 1
          grain_note = weak_part['grain_axis_used'].to_s.empty? ? '' : ", serat #{weak_part['grain_axis_used']}"
          extra_spec_rows << "<tr><th>Bagian Paling Kritis</th><td>#{escape_html(weak_part['name'])} (#{escape_html(weak_part['material_name'])}#{escape_html(grain_note)}, SF #{format('%.2f', weak_part['min_safety_factor'])}x)</td></tr>"
        end
        combined_warnings = (data['warnings'] + data['joint_warnings']).uniq
        unless combined_warnings.empty?
          warn_html = combined_warnings.map { |w| escape_html(w) }.join('<br>')
          extra_spec_rows << "<tr><th>Peringatan Teknis</th><td>#{warn_html}</td></tr>"
        end
        if fracture_active?(fracture)
          extra_spec_rows << "<tr><th>Ilustrasi Retak &amp; Patah</th><td><strong>#{escape_html(fracture_headline(fracture, data['force_kg']))}</strong><br><small>#{escape_html(fracture['note'])}</small></td></tr>"
        end
        if lifetime
          extra_spec_rows << "<tr><th>Estimasi Umur Pakai</th><td><strong>#{escape_html(lifetime_metrics_line(lifetime))}</strong><br><small>#{escape_html(lifetime['note'])}</small></td></tr>"
        end

        parts_section_html = +''
        unless parts_summary.empty?
          rows_html = parts_summary.map do |part|
            p_sf = part['min_safety_factor'].to_f
            p_kritis = part['status_aman'] == 'KRITIS' || p_sf < 1.0
            p_cls = p_kritis ? 'kritis' : (p_sf < 1.5 ? 'caution' : 'aman')
            "<tr>" \
              "<td>#{escape_html(part['name'])}</td>" \
              "<td>#{escape_html(part['material_name'])}</td>" \
              "<td>#{format('%.2f', part['max_von_mises_mpa'])} MPa</td>" \
              "<td>#{format('%.2f', part['max_displacement_mm'])} mm</td>" \
              "<td>#{format('%.2f', part['min_safety_factor'])}x</td>" \
              "<td><span class=\"pill #{p_cls}\">#{escape_html(part['status_aman'])}</span></td>" \
              '</tr>'
          end.join("\n")

          parts_section_html = <<~PARTS_HTML
            <h2>Rincian Kekuatan per Bagian</h2>
            <table class="parts-table">
              <thead>
                <tr>
                  <th>Nama Bagian</th>
                  <th>Bahan</th>
                  <th>Tegangan Maks</th>
                  <th>Lendutan</th>
                  <th>Faktor Keamanan</th>
                  <th>Status</th>
                </tr>
              </thead>
              <tbody>
                #{rows_html}
              </tbody>
            </table>
          PARTS_HTML
        end

        <<~HTML
          <!DOCTYPE html>
          <html lang="id">
          <head>
            <meta charset="utf-8">
            <title>Laporan Analisis - #{escape_html(data['part_name'])}</title>
            <style>
              body { font-family: "Segoe UI", Arial, sans-serif; color: #0f172a; margin: 28px auto; max-width: 820px; line-height: 1.5; }
              .hero { background: #1d5fd6; color: #fff; padding: 18px 22px; border-radius: 12px; display: flex; justify-content: space-between; align-items: center; }
              .hero h1 { margin: 0; font-size: 20px; }
              .hero small { display: block; opacity: 0.88; font-size: 12px; }
              .status { margin: 16px 0; padding: 14px 18px; border-radius: 10px; border: 1px solid; font-weight: 700; display: flex; justify-content: space-between; flex-wrap: wrap; gap: 10px; }
              .status.aman { background: #ecfdf5; border-color: #10b981; color: #065f46; }
              .status.caution { background: #fffbeb; border-color: #f59e0b; color: #92400e; }
              .status.kritis { background: #fef2f2; border-color: #ef4444; color: #991b1b; }
              .shot { margin: 14px 0; border: 1px solid #cbd5e1; border-radius: 10px; overflow: hidden; background: #f8fafc; text-align: center; }
              .shot img { max-width: 100%; height: auto; display: block; margin: 0 auto; }
              h2 { margin-top: 22px; font-size: 16px; color: #0f172a; }
              table { width: 100%; border-collapse: collapse; margin-top: 14px; font-size: 13px; }
              th, td { padding: 9px 12px; border: 1px solid #e2e8f0; text-align: left; }
              th { width: 34%; background: #f8fafc; color: #475569; }
              .parts-table th { width: auto; }
              .pill { display: inline-block; padding: 2px 8px; border-radius: 999px; font-size: 11px; font-weight: 700; }
              .pill.aman { background: #dcfce7; color: #166534; }
              .pill.caution { background: #fef3c7; color: #92400e; }
              .pill.kritis { background: #fee2e2; color: #991b1b; }
              .note { margin-top: 16px; padding: 12px 16px; border-radius: 10px; background: #eff6ff; border: 1px solid #bfdbfe; font-size: 13px; }
              @media print { body { margin: 12px; } .no-print { display: none; } }
            </style>
          </head>
          <body>
            <div class="hero">
              <div>
                <h1>Laporan Analisis Kekuatan Komponen</h1>
                <small>#{escape_html(data['part_name'])} · #{escape_html(data['generated_at'])}</small>
              </div>
              <button class="no-print" onclick="window.print()" style="padding:7px 14px;border-radius:8px;border:none;font-weight:600;cursor:pointer;">Cetak / Simpan PDF</button>
            </div>
            <div class="status #{badge_cls}">
              <span>STATUS: #{escape_html(status_label)} (SF #{format('%.2f', sf_val)}x)</span>
              <span>Tegangan Maksimum: #{format('%.2f', s['max_von_mises_mpa'])} MPa · Lendutan: #{format('%.2f', s['max_displacement_mm'])} mm</span>
            </div>
            <div class="shot">#{img_tag}</div>
            <table>
              <tr><th>Dimensi Komponen</th><td>#{format_num(dims['panjang'])} × #{format_num(dims['lebar'])} × #{format_num(dims['tebal'])} mm</td></tr>
              <tr><th>Material</th><td>#{escape_html(mat['name'])}#{mat_tag} (Modulus E #{format('%.0f', mat['elastic_modulus_mpa'])} MPa, Batas Kuat #{format('%.0f', s['safety_factor_limit_mpa'])} MPa)</td></tr>
              #{mat_src_row}
              <tr><th>Tumpuan</th><td>#{escape_html(data['support_label'])}</td></tr>
              <tr><th>Beban Rencana</th><td>#{format_num(data['force_kg'])} kg (#{format_num(data['force_n'])} N) arah #{escape_html(data['load_direction'])} pada #{escape_html(data['load_label'])}</td></tr>
              <tr><th>Selisih Kesetimbangan Reaksi</th><td>#{format('%.2f', data['equilibrium_error_percent'])}%</td></tr>
              #{extra_spec_rows}
            </table>
            #{parts_section_html}
            <div class="note"><strong>Kesimpulan:</strong> #{conclusion}</div>
          </body>
          </html>
        HTML
      end

      def build_csv(data)
        s = data['summary']
        dims = data['dimensions_mm']
        mat = data['material']
        parts_summary = data['parts_summary'] || []
        fracture = data['fracture']
        lifetime = data['lifetime']

        CSV.generate do |csv|
          csv << %w[Parameter Nilai]
          csv << ['Nama Komponen', data['part_name']]
          csv << ['Tanggal', data['generated_at']]
          csv << ['Sumber Model', data['source']]
          csv << ['Panjang (mm)', dims['panjang']]
          csv << ['Lebar (mm)', dims['lebar']]
          csv << ['Tebal (mm)', dims['tebal']]
          csv << ['Material', mat['name']]
          csv << ['Sumber Data Bahan', mat['source']] unless mat['source'].to_s.strip.empty?
          csv << ['Batas Kuat Bahan (MPa)', format('%.2f', s['safety_factor_limit_mpa'])]
          csv << ['Tumpuan', data['support_label']]
          csv << ['Lokasi Beban', data['load_label']]
          csv << ['Gaya Beban (kg)', format_num(data['force_kg'])]
          csv << ['Gaya Beban (N)', format_num(data['force_n'])]
          csv << ['Arah Beban', data['load_direction']]
          csv << ['Status Kelayakan', s['status_aman']]
          csv << ['Faktor Keamanan (SF)', format('%.2f', s['min_safety_factor'])]
          csv << ['Tegangan Maksimum (MPa)', format('%.2f', s['max_von_mises_mpa'])]
          csv << ['Lendutan Maksimum (mm)', format('%.2f', s['max_displacement_mm'])]
          csv << ['Selisih Reaksi (%)', format('%.2f', data['equilibrium_error_percent'])]

          if fracture_active?(fracture)
            csv << ['Ilustrasi retak - Status', fracture_headline(fracture, data['force_kg'])]
            csv << ['Ilustrasi retak - Keterangan', fracture['note']]
          end

          if lifetime
            csv << ['Estimasi umur pakai (tahun)', "#{format_num(lifetime['safe_years_min'])} - #{format_num(lifetime['safe_years_max'])}"]
            csv << ['Estimasi umur pakai - Siklus Aman', lifetime['estimated_safe_cycles'].round.to_s]
            csv << ['Estimasi umur pakai - Pengikisan (%)', format_num(lifetime['damage_at_horizon_percent'])]
            csv << ['Estimasi umur pakai - Keterangan', lifetime['note']]
          end

          unless parts_summary.empty?
            csv << []
            csv << ['Rincian Kekuatan per Bagian']
            csv << ['Nama Bagian', 'Bahan', 'Tegangan Maks (MPa)', 'Lendutan Maks (mm)', 'Faktor Keamanan (SF)', 'Status']
            parts_summary.each do |part|
              csv << [
                part['name'],
                part['material_name'],
                format('%.2f', part['max_von_mises_mpa']),
                format('%.2f', part['max_displacement_mm']),
                format('%.2f', part['min_safety_factor']),
                part['status_aman']
              ]
            end
          end
        end
      end

      def normalize_parts_summary(raw_list, default_mat_name)
        return [] unless raw_list.is_a?(Array)

        raw_list.filter_map do |item|
          next unless item.is_a?(Hash)

          mat_field = item['material_name'] || item[:material_name] || item['material'] || item[:material]
          mat_name = if mat_field.is_a?(Hash)
                       (mat_field['name'] || mat_field[:name] || default_mat_name).to_s
                     elsif !mat_field.to_s.strip.empty?
                       mat_field.to_s
                     else
                       default_mat_name
                     end

          {
            'id' => (item['id'] || item[:id] || '').to_s,
            'name' => (item['name'] || item[:name] || item['part_name'] || item[:part_name] || 'Bagian').to_s,
            'material_name' => mat_name,
            'grain_axis_used' => (item['grain_axis_used'] || item[:grain_axis_used] || '').to_s,
            'max_von_mises_mpa' => (item['max_von_mises_mpa'] || item[:max_von_mises_mpa] || 0.0).to_f,
            'max_displacement_mm' => (item['max_displacement_mm'] || item[:max_displacement_mm] || 0.0).to_f,
            'min_safety_factor' => (item['min_safety_factor'] || item[:min_safety_factor] || 0.0).to_f,
            'status_aman' => (item['status_aman'] || item[:status_aman] || 'AMAN').to_s
          }
        end
      end
      private_class_method :normalize_parts_summary

      def constitutive_model_label(mat, parts_summary)
        cat = (mat['category'] || '').to_s.downcase
        has_grain = parts_summary.any? { |p| !p['grain_axis_used'].to_s.empty? }
        if has_grain || %w[solid_wood kayu_solid].include?(cat)
          'Ortotropik Serat Kayu (Tsai-Hill / Engineering Constants)'
        elsif %w[brittle_glass_stone brittle glass_stone].include?(cat)
          'Getas / Rankine Tegangan Tarik Utama'
        elsif %w[fibreboard fiberboard mdf_pb particleboard engineered_wood plywood].include?(cat)
          'Elastis Panel (Von Mises + Batas Tarik Utama)'
        else
          'Isotropik Elastis Linear (Von Mises)'
        end
      end
      private_class_method :constitutive_model_label

      def normalize_fracture(raw)
        return nil unless raw.is_a?(Hash) && !raw.empty?

        crit = raw['critical_load_percent'] || raw[:critical_load_percent]
        crit_val = crit.nil? ? nil : crit.to_f
        avail = if raw.key?('available')
                  !!raw['available']
                elsif raw.key?(:available)
                  !!raw[:available]
                elsif raw.key?('active')
                  !!raw['active']
                elsif raw.key?(:active)
                  !!raw[:active]
                else
                  !crit_val.nil? && crit_val < 100.0
                end

        raw_note = (raw['note'] || raw[:note]).to_s.strip
        note = if raw_note.empty?
                 FRACTURE_DISCLAIMER
               elsif raw_note.downcase.include?('ilustrasi retak')
                 raw_note
               else
                 "Ilustrasi retak: #{raw_note}"
               end

        {
          'available' => avail,
          'is_illustrative' => raw.key?('is_illustrative') ? !!raw['is_illustrative'] : (raw.key?(:is_illustrative) ? !!raw[:is_illustrative] : true),
          'critical_load_percent' => crit_val,
          'label_required' => (raw['label_required'] || raw[:label_required] || 'Ilustrasi retak').to_s,
          'note' => note
        }
      end
      private_class_method :normalize_fracture

      def normalize_lifetime(raw)
        return nil unless raw.is_a?(Hash) && !raw.empty?

        raw_note = (raw['note'] || raw[:note]).to_s.strip
        note = if raw_note.empty?
                 LIFETIME_DISCLAIMER
               elsif raw_note.downcase.include?('estimasi umur pakai')
                 raw_note
               else
                 "Estimasi umur pakai: #{raw_note}"
               end

        {
          'safe_years_min' => (raw['safe_years_min'] || raw[:safe_years_min] || 0.0).to_f,
          'safe_years_max' => (raw['safe_years_max'] || raw[:safe_years_max] || 0.0).to_f,
          'estimated_safe_cycles' => (raw['estimated_safe_cycles'] || raw[:estimated_safe_cycles] || 0.0).to_f,
          'damage_at_horizon_percent' => (raw['damage_at_horizon_percent'] || raw[:damage_at_horizon_percent] || 0.0).to_f,
          'horizon_years' => (raw['horizon_years'] || raw[:horizon_years] || 0.0).to_f,
          'note' => note
        }
      end
      private_class_method :normalize_lifetime

      def fracture_active?(frac)
        return false unless frac.is_a?(Hash)

        crit = frac['critical_load_percent']
        frac['available'] == true || (!crit.nil? && crit.to_f < 100.0)
      end
      private_class_method :fracture_active?

      def fracture_headline(frac, force_kg = nil)
        crit = frac['critical_load_percent']
        if !crit.nil? && crit.to_f < 100.0
          kg_note = force_kg && force_kg.to_f.positive? ? " (~#{format_num(force_kg.to_f * crit.to_f / 100.0)} kg)" : ''
          "Mulai kritis pada #{format_num(crit)}% beban#{kg_note} (Ilustrasi retak)"
        else
          'Ilustrasi retak aktif pada zona tegangan tinggi'
        end
      end
      private_class_method :fracture_headline

      def lifetime_metrics_line(lt)
        "#{format_num(lt['safe_years_min'])} - #{format_num(lt['safe_years_max'])} tahun | " \
          "#{format_cycles(lt['estimated_safe_cycles'])} siklus | " \
          "#{format_num(lt['damage_at_horizon_percent'])}% pengikisan"
      end
      private_class_method :lifetime_metrics_line

      def render_parts_table_pdf(cmds, start_y, parts)
        y = start_y
        cmds << pdf_text(38, y, 'Rincian Kekuatan per Bagian', size: 11.0, bold: true, rgb: [0.08, 0.12, 0.20])
        y -= 8.0

        # Header row
        hdr_h = 20.0
        hdr_bottom = y - hdr_h
        cmds << "0.14 0.31 0.62 rg 38 #{hdr_bottom.round(2)} 519 #{hdr_h.round(1)} re f"
        cmds << pdf_text(44, hdr_bottom + 6, 'Nama Bagian', size: 8.3, bold: true, rgb: [1, 1, 1])
        cmds << pdf_text(170, hdr_bottom + 6, 'Bahan', size: 8.3, bold: true, rgb: [1, 1, 1])
        cmds << pdf_text(290, hdr_bottom + 6, 'Tegangan Maks', size: 8.3, bold: true, rgb: [1, 1, 1])
        cmds << pdf_text(368, hdr_bottom + 6, 'Lendutan', size: 8.3, bold: true, rgb: [1, 1, 1])
        cmds << pdf_text(436, hdr_bottom + 6, 'SF', size: 8.3, bold: true, rgb: [1, 1, 1])
        cmds << pdf_text(492, hdr_bottom + 6, 'Status', size: 8.3, bold: true, rgb: [1, 1, 1])
        y = hdr_bottom

        row_h = 18.0
        parts.each_with_index do |part, idx|
          row_bottom = y - row_h
          fill = idx.even? ? '0.96 0.97 0.99' : '1.00 1.00 1.00'
          cmds << "#{fill} rg 38 #{row_bottom.round(2)} 519 #{row_h.round(1)} re f"
          cmds << "0.86 0.89 0.94 RG 0.5 w 38 #{row_bottom.round(2)} 519 #{row_h.round(1)} re S"

          is_crit = part['status_aman'] == 'KRITIS'
          status_rgb = is_crit ? [0.72, 0.11, 0.11] : [0.02, 0.44, 0.28]

          cmds << pdf_text(44, row_bottom + 5, truncate_text(part['name'], 24), size: 8.2, bold: true, rgb: [0.08, 0.12, 0.20])
          cmds << pdf_text(170, row_bottom + 5, truncate_text(part['material_name'], 22), size: 8.0, rgb: [0.22, 0.29, 0.39])
          cmds << pdf_text(290, row_bottom + 5, "#{format('%.2f', part['max_von_mises_mpa'])} MPa", size: 8.2, rgb: [0.08, 0.12, 0.20])
          cmds << pdf_text(368, row_bottom + 5, "#{format('%.2f', part['max_displacement_mm'])} mm", size: 8.2, rgb: [0.08, 0.12, 0.20])
          cmds << pdf_text(436, row_bottom + 5, "#{format('%.2f', part['min_safety_factor'])}x", size: 8.2, rgb: [0.08, 0.12, 0.20])
          cmds << pdf_text(492, row_bottom + 5, part['status_aman'], size: 8.2, bold: true, rgb: status_rgb)
          y = row_bottom
        end
        y
      end
      private_class_method :render_parts_table_pdf

      def build_parts_continuation_pages(data, parts_summary)
        rows_per_page = 34
        pages = []
        parts_summary.each_slice(rows_per_page) do |slice|
          p_cmds = []
          p_cmds << '0.11 0.37 0.84 rg 0 792 595 50 re f'
          p_cmds << pdf_text(38, 818, 'LAPORAN ANALISIS KEKUATAN (LANJUTAN)', size: 13.5, bold: true, rgb: [1, 1, 1])
          p_cmds << pdf_text(38, 801, "StressTest Studio · #{data['part_name']} · #{data['generated_at']}", size: 9.0, rgb: [0.85, 0.92, 1.0])
          render_parts_table_pdf(p_cmds, 768.0, slice)
          pages << p_cmds
        end
        pages
      end
      private_class_method :build_parts_continuation_pages

      def format_cycles(val)
        n = val.to_f.round
        n.to_s.reverse.gsub(/(\d{3})(?=\d)/, '\\1.').reverse
      end
      private_class_method :format_cycles

      def truncate_text(str, max_len)
        s = str.to_s
        return s if s.length <= max_len

        "#{s[0, [max_len - 3, 1].max]}..."
      end
      private_class_method :truncate_text

      def recommendation_text(s, is_aman)
        if is_aman
          "Struktur kuat menahan beban dengan Faktor Keamanan #{format('%.2f', s['min_safety_factor'])}x (tegangan di bawah batas #{format('%.0f', s['safety_factor_limit_mpa'])} MPa)."
        else
          'Beban melebihi batas kekuatan bahan (SF < 1.0x). Disarankan menebalkan papan, memilih material lebih kuat, atau menambah penopang.'
        end
      end

      def pdf_text(x, y, text, size: 10, bold: false, rgb: [0, 0, 0])
        font = bold ? '/F2' : '/F1'
        escaped = pdf_escape(text)
        format('BT %s %.1f Tf %.2f %.2f %.2f rg %.2f %.2f Td (%s) Tj ET', font, size, rgb[0], rgb[1], rgb[2], x, y, escaped)
      end

      def pdf_escape(str)
        ascii = str.to_s
                   .gsub('×', 'x')
                   .gsub('·', '|')
                   .gsub('—', '-')
                   .gsub('–', '-')
                   .gsub('✓', 'AMAN')
                   .gsub('⚠', '!')
                   .encode('Windows-1252', invalid: :replace, undef: :replace, replace: '?')
        ascii.gsub('\\', '\\\\\\\\').gsub('(', '\\(').gsub(')', '\\)').b
      end

      def decode_jpeg(b64)
        clean = b64.to_s.sub(/\Adata:image\/[^;]+;base64,/i, '').strip
        return nil if clean.empty?

        bytes = Base64.decode64(clean)
        bytes.bytesize > 16 ? bytes : nil
      rescue StandardError
        nil
      end

      def extract_jpeg_info(bytes)
        return nil unless bytes.getbyte(0) == 0xFF && bytes.getbyte(1) == 0xD8

        i = 2
        len = bytes.bytesize
        while i + 4 < len
          while i < len && bytes.getbyte(i) != 0xFF
            i += 1
          end
          while i < len && bytes.getbyte(i) == 0xFF
            i += 1
          end
          break if i >= len

          marker = bytes.getbyte(i)
          i += 1
          break if marker == 0xD9 || marker == 0xDA
          next if marker == 0x00 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)

          seg_len = bytes.byteslice(i, 2)&.unpack1('n')
          break if seg_len.nil? || seg_len < 2 || i + seg_len > len

          if [0xC0, 0xC1, 0xC2].include?(marker) && seg_len >= 7
            h, w, comp = bytes.byteslice(i + 3, 5).unpack('nnC')
            return { width: w, height: h, components: comp }
          end
          i += seg_len
        end
        nil
      end

      def write_atomically(dest_path, content_bytes)
        Tempfile.create(['.stresstest-rep-', File.extname(dest_path)], File.dirname(dest_path), binmode: true) do |tmp|
          tmp.write(content_bytes)
          tmp.flush
          tmp.fsync
          tmp.close
          File.rename(tmp.path, dest_path)
        end
      end

      def escape_html(val)
        val.to_s.gsub('&', '&amp;').gsub('<', '&lt;').gsub('>', '&gt;').gsub('"', '&quot;')
      end

      def sanitize_slug(name)
        s = name.to_s.downcase.gsub(/[^a-z0-9]+/, '_').gsub(/\A_|_\z/, '')
        s.empty? ? 'komponen' : s
      end

      def default_dir
        path = Sketchup.active_model&.path.to_s if defined?(Sketchup) && Sketchup.respond_to?(:active_model)
        return File.dirname(path) unless path.empty?

        File.join(Dir.home, 'Documents')
      rescue StandardError
        Dir.tmpdir
      end

      def format_num(value)
        rounded = value.to_f.round(1)
        format('%.1f', rounded).sub(/0+\z/, '').sub(/\.\z/, '')
      end

      def format_size(bytes)
        kb = bytes.to_f / 1024.0
        return format('%.2f MB', kb / 1024.0) if kb >= 1024.0

        format('%.1f KB', kb)
      end
    end
  end
end
