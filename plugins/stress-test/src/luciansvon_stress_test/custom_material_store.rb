# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'securerandom'
require 'tempfile'

module Luciansvon
  module StressTest
    # Persists user-defined Inventor-style custom materials on disk with strict
    # physical property validation, auto-computed shear modulus, and JSON library I/O.
    module CustomMaterialStore
      SCHEMA_VERSION = 1 unless const_defined?(:SCHEMA_VERSION, false)

      SAFETY_CRITERIA = %w[bending_strength yield_strength ultimate_strength].freeze unless const_defined?(:SAFETY_CRITERIA, false)

      CATEGORY_DEFAULTS = {
        'engineered_wood' => {
          label: 'Papan Olahan (Multipleks / Blockboard)',
          group_key: 'papan_olahan',
          group_label: 'Papan Olahan',
          safety_criterion: 'bending_strength',
          k_def_sc1: 0.80,
          k_def_sc2: 1.00,
          e_range: [1_500.0, 18_000.0],
          rho_range: [350.0, 950.0],
          mor_range: [12.0, 80.0],
          poisson_default: 0.35
        }.freeze,
        'solid_wood' => {
          label: 'Kayu Utuh / Solid',
          group_key: 'kayu_utuh',
          group_label: 'Kayu Utuh',
          safety_criterion: 'bending_strength',
          k_def_sc1: 0.60,
          k_def_sc2: 0.80,
          e_range: [5_000.0, 22_000.0],
          rho_range: [300.0, 1_150.0],
          mor_range: [30.0, 180.0],
          poisson_default: 0.35
        }.freeze,
        'fibreboard' => {
          label: 'Papan Serat / Partikel (MDF / Particle Board)',
          group_key: 'papan_olahan',
          group_label: 'Papan Olahan',
          safety_criterion: 'bending_strength',
          k_def_sc1: 2.25,
          k_def_sc2: 3.00,
          e_range: [1_200.0, 6_000.0],
          rho_range: [500.0, 950.0],
          mor_range: [8.0, 50.0],
          poisson_default: 0.30
        }.freeze,
        'steel' => {
          label: 'Baja / Besi Struktural',
          group_key: 'logam_rangka',
          group_label: 'Logam Rangka',
          safety_criterion: 'yield_strength',
          k_def_sc1: 0.0,
          k_def_sc2: 0.0,
          e_range: [170_000.0, 230_000.0],
          rho_range: [7_400.0, 8_200.0],
          mor_range: [150.0, 1_500.0],
          poisson_default: 0.30
        }.freeze,
        'aluminium' => {
          label: 'Aluminium & Paduan Ringan',
          group_key: 'logam_rangka',
          group_label: 'Logam Rangka',
          safety_criterion: 'yield_strength',
          k_def_sc1: 0.0,
          k_def_sc2: 0.0,
          e_range: [55_000.0, 85_000.0],
          rho_range: [2_400.0, 3_000.0],
          mor_range: [60.0, 600.0],
          poisson_default: 0.33
        }.freeze,
        'brittle_glass_stone' => {
          label: 'Kaca / Batu Alam (Getas)',
          group_key: 'kaca_batu_akrilik',
          group_label: 'Kaca, Batu & Akrilik',
          safety_criterion: 'bending_strength',
          k_def_sc1: 0.0,
          k_def_sc2: 0.0,
          e_range: [20_000.0, 110_000.0],
          rho_range: [2_100.0, 3_200.0],
          mor_range: [5.0, 250.0],
          poisson_default: 0.23
        }.freeze,
        'polymer_acrylic' => {
          label: 'Akrilik / Polimer Struktural',
          group_key: 'kaca_batu_akrilik',
          group_label: 'Kaca, Batu & Akrilik',
          safety_criterion: 'yield_strength',
          k_def_sc1: 1.20,
          k_def_sc2: 1.40,
          e_range: [1_000.0, 6_000.0],
          rho_range: [900.0, 1_600.0],
          mor_range: [20.0, 160.0],
          poisson_default: 0.37
        }.freeze
      }.freeze unless const_defined?(:CATEGORY_DEFAULTS, false)

      module_function

      def store_path
        override = ENV['BIMA_STRESSTEST_CUSTOM_MATERIALS_PATH'].to_s.strip
        return override unless override.empty?

        local_app = ENV['LOCALAPPDATA'].to_s.strip
        if !local_app.empty?
          File.join(local_app, 'Luciansvon', 'StressTest', 'custom_materials.json')
        else
          File.join(Dir.home, '.luciansvon', 'stresstest', 'custom_materials.json')
        end
      end

      def categories_payload
        CATEGORY_DEFAULTS.map do |key, meta|
          {
            key: key,
            label: meta[:label],
            group_key: meta[:group_key],
            group_label: meta[:group_label],
            safety_criterion: meta[:safety_criterion],
            k_def_sc1: meta[:k_def_sc1],
            k_def_sc2: meta[:k_def_sc2],
            poisson_default: meta[:poisson_default]
          }
        end
      end

      def effective_strength_mpa(mat)
        crit = (mat[:safety_criterion] || mat['safety_criterion']).to_s
        bend = parse_finite_float(mat[:bending_strength_mpa] || mat['bending_strength_mpa'])
        yld = parse_finite_float(mat[:yield_strength_mpa] || mat['yield_strength_mpa'])
        ult = parse_finite_float(mat[:ultimate_strength_mpa] || mat['ultimate_strength_mpa'])
        val = case crit
              when 'yield_strength' then yld || bend || ult
              when 'ultimate_strength' then ult || bend || yld
              else bend || yld || ult
              end
        val.to_f
      end

      def compute_shear_modulus(elastic_modulus_mpa, poisson_ratio)
        e = elastic_modulus_mpa.to_f
        nu = poisson_ratio.to_f
        return 0.0 unless e.finite? && e.positive? && nu.finite? && nu > -1.0 && nu < 0.5

        (e / (2.0 * (1.0 + nu))).round(2)
      end

      def load_all
        path = store_path
        return [] unless File.file?(path)

        raw = File.read(path, encoding: 'UTF-8')
        parsed = JSON.parse(raw)
        items = if parsed.is_a?(Hash) && parsed['materials'].is_a?(Array)
                  parsed['materials']
                elsif parsed.is_a?(Array)
                  parsed
                else
                  []
                end

        items.filter_map { |entry| normalize_stored_entry(entry) }
      rescue StandardError
        []
      end

      def find(id)
        key = id.to_s.strip
        return nil if key.empty?

        load_all.find { |m| m[:id] == key }
      end

      def validate_custom_material(raw_attrs, existing_id: nil, existing_materials: nil)
        attrs = stringify_keys(raw_attrs)
        errors = []
        warnings = []

        name = attrs['name'].to_s.strip
        if name.empty?
          errors << 'Nama bahan wajib diisi.'
        elsif name.length > 80
          errors << 'Nama bahan maksimal 80 karakter.'
        end

        category = attrs['category'].to_s.strip
        cat_meta = CATEGORY_DEFAULTS[category]
        errors << 'Golongan bahan harus dipilih dari daftar standar.' if cat_meta.nil?

        source = attrs['source'].to_s.strip
        if source.empty?
          errors << 'Sumber data atau acuan wajib diisi (mis. brosur pabrik, SNI, atau hasil uji).'
        elsif source.length > 180
          errors << 'Sumber data maksimal 180 karakter.'
        end

        e_mpa = parse_finite_float(attrs['elastic_modulus_mpa'])
        if e_mpa.nil? || e_mpa < 10.0 || e_mpa > 1_000_000.0
          errors << 'Modulus Elastisitas (E) wajib berada antara 10 hingga 1.000.000 MPa.'
        end

        nu = parse_finite_float(attrs['poisson_ratio'])
        if nu.nil? || nu < 0.05 || nu > 0.49
          errors << 'Rasio Poisson wajib berada antara 0,05 hingga 0,49.'
        end

        rho = parse_finite_float(attrs['density_kg_m3'])
        if rho.nil? || rho < 50.0 || rho > 25_000.0
          errors << 'Berat jenis wajib berada antara 50 hingga 25.000 kg/m³.'
        end

        sigma_bend = parse_finite_float(attrs['bending_strength_mpa'])
        raw_yield = attrs['yield_strength_mpa']
        sigma_y = if raw_yield.nil? || raw_yield.to_s.strip.empty?
                    sigma_bend
                  else
                    parse_finite_float(raw_yield)
                  end
        sigma_bend ||= sigma_y

        if sigma_bend.nil? || sigma_bend < 0.5 || sigma_bend > 5_000.0
          errors << 'Kuat lentur / batas aman wajib berada antara 0,5 hingga 5.000 MPa (tidak boleh 0 MPa).'
        end
        if sigma_y.nil? || sigma_y < 0.5 || sigma_y > 5_000.0
          errors << 'Batas luluh (Yield Strength) wajib berada antara 0,5 hingga 5.000 MPa.'
        end

        raw_ult = attrs['ultimate_strength_mpa']
        sigma_u = if raw_ult.nil? || raw_ult.to_s.strip.empty?
                    sigma_y || sigma_bend
                  else
                    parse_finite_float(raw_ult)
                  end
        if sigma_y && (sigma_u.nil? || sigma_u < sigma_y || sigma_u > 8_000.0)
          errors << 'Kuat tarik maksimum (UTS) harus berupa angka >= Batas luluh (Yield).'
        end

        raw_crit = attrs['safety_criterion'].to_s.strip
        safety_criterion = SAFETY_CRITERIA.include?(raw_crit) ? raw_crit : (cat_meta ? cat_meta[:safety_criterion] : 'bending_strength')

        default_k1 = cat_meta ? cat_meta[:k_def_sc1] : 0.80
        default_k2 = cat_meta ? cat_meta[:k_def_sc2] : 1.00
        k1 = parse_finite_float_or(attrs['k_def_sc1'], default_k1)
        k2 = parse_finite_float_or(attrs['k_def_sc2'], default_k2)
        if k1.nil? || k1 < 0.0 || k1 > 5.0
          errors << 'Faktor rayapan ruang kering (k_def SC1) harus antara 0 hingga 5.'
        elsif k2.nil? || k2 < k1 || k2 > 6.0
          errors << 'Faktor rayapan ruang lembap (k_def SC2) harus >= k_def SC1 dan maksimal 6.'
        end

        if existing_materials.is_a?(Array) && !name.empty?
          edit_id = (existing_id || attrs['id']).to_s.strip
          dup = existing_materials.find do |m|
            m_id = (m[:id] || m['id']).to_s.strip
            m_name = (m[:name] || m['name']).to_s.strip
            m_name.casecmp?(name) && (edit_id.empty? || m_id != edit_id)
          end
          errors << "Nama bahan \"#{name}\" sudah ada di pustaka. Gunakan nama lain." if dup
        end

        eff_limit = case safety_criterion
                    when 'yield_strength' then sigma_y
                    when 'ultimate_strength' then sigma_u
                    else sigma_bend
                    end
        if cat_meta
          if e_mpa && (e_mpa < cat_meta[:e_range][0] * 0.4 || e_mpa > cat_meta[:e_range][1] * 2.5)
            warnings << "Periksa lagi Modulus Elastisitas (#{e_mpa.round(1)} MPa) karena jauh di luar rentang umum #{cat_meta[:label]}."
          end
          if rho && (rho < cat_meta[:rho_range][0] * 0.5 || rho > cat_meta[:rho_range][1] * 1.8)
            warnings << "Periksa lagi Berat Jenis (#{rho.round(1)} kg/m³) karena jauh di luar rentang umum #{cat_meta[:label]}."
          end
          if eff_limit && (eff_limit < cat_meta[:mor_range][0] * 0.35 || eff_limit > cat_meta[:mor_range][1] * 2.5)
            warnings << "Periksa lagi Batas Kuat (#{eff_limit.round(1)} MPa) karena tidak lazim untuk #{cat_meta[:label]}."
          end
        end

        return { valid: false, errors: errors, warnings: warnings, material: nil } unless errors.empty?

        target_id = (existing_id || attrs['id']).to_s.strip
        target_id = generate_custom_id(name) if target_id.empty? || !target_id.start_with?('custom_')
        shear_mpa = compute_shear_modulus(e_mpa, nu)
        desc = attrs['description'].to_s.strip
        desc = "Model elastis linear isotropik golongan #{cat_meta[:label]}." if desc.empty?

        built = build_material_hash(
          id: target_id,
          name: name,
          category: category,
          cat_meta: cat_meta,
          safety_criterion: safety_criterion,
          elastic_modulus_mpa: e_mpa.round(2),
          poisson_ratio: nu.round(4),
          shear_modulus_mpa: shear_mpa,
          bending_strength_mpa: sigma_bend.round(2),
          yield_strength_mpa: sigma_y.round(2),
          ultimate_strength_mpa: sigma_u.round(2),
          density_kg_m3: rho.round(2),
          k_def_sc1: k1.round(3),
          k_def_sc2: k2.round(3),
          source: source,
          description: desc
        )

        { valid: true, errors: [], warnings: warnings, material: built }
      end

      def save(raw_attrs, all_existing: nil)
        existing_custom = load_all
        merged_existing = all_existing.is_a?(Array) ? all_existing : existing_custom
        attrs = stringify_keys(raw_attrs)
        edit_id = attrs['id'].to_s.strip
        edit_id = nil unless edit_id.start_with?('custom_') && existing_custom.any? { |m| m[:id] == edit_id }

        validation = validate_custom_material(attrs, existing_id: edit_id, existing_materials: merged_existing)
        unless validation[:valid]
          return {
            ok: false,
            errors: validation[:errors],
            warnings: validation[:warnings],
            message: validation[:errors].first
          }
        end

        mat = validation[:material]
        idx = existing_custom.index { |m| m[:id] == mat[:id] }
        if idx
          existing_custom[idx] = mat
        else
          existing_custom << mat
        end

        write_all!(existing_custom)

        {
          ok: true,
          material: mat,
          warnings: validation[:warnings],
          errors: [],
          message: "Bahan \"#{mat[:name]}\" tersimpan ke Pustaka Pribadi."
        }
      rescue StandardError => e
        { ok: false, errors: [e.message], warnings: [], message: "Gagal menyimpan bahan: #{e.message}" }
      end

      def delete(id)
        key = id.to_s.strip
        existing_custom = load_all
        removed = existing_custom.find { |m| m[:id] == key }
        unless removed
          return { ok: false, deleted_id: nil, message: 'Bahan bawaan terkunci tidak dapat dihapus atau bahan tidak ditemukan.' }
        end

        remaining = existing_custom.reject { |m| m[:id] == key }
        write_all!(remaining)
        {
          ok: true,
          deleted_id: key,
          deleted_name: removed[:name],
          message: "Bahan \"#{removed[:name]}\" dihapus dari Pustaka Pribadi."
        }
      rescue StandardError => e
        { ok: false, deleted_id: nil, message: "Gagal menghapus bahan: #{e.message}" }
      end

      def export_to_file(dest_path)
        items = load_all
        payload = {
          'schema_version' => SCHEMA_VERSION,
          'exported_at' => Time.now.strftime('%Y-%m-%d %H:%M:%S'),
          'materials' => items.map { |m| serialize_for_disk(m) }
        }
        write_json_atomically(dest_path, payload)
        {
          ok: true,
          count: items.length,
          path: dest_path,
          message: "Pustaka bahan (#{items.length} bahan pribadi) berhasil diekspor."
        }
      rescue StandardError => e
        { ok: false, message: "Gagal mengekspor pustaka bahan: #{e.message}" }
      end

      def import_from_file(src_path, builtin_materials: [])
        unless File.file?(src_path)
          return { ok: false, imported_count: 0, skipped_count: 0, errors: ['Berkas pustaka tidak ditemukan.'], message: 'Berkas tidak ditemukan.' }
        end

        parsed = JSON.parse(File.read(src_path, encoding: 'UTF-8'))
        raw_list = if parsed.is_a?(Hash) && parsed['materials'].is_a?(Array)
                     parsed['materials']
                   elsif parsed.is_a?(Array)
                     parsed
                   else
                     return { ok: false, imported_count: 0, skipped_count: 0, errors: ['Format berkas pustaka bahan tidak dikenali.'], message: 'Format JSON pustaka tidak valid.' }
                   end

        current = load_all
        imported_count = 0
        skipped_count = 0
        errors = []

        raw_list.each_with_index do |raw_item, idx|
          unless raw_item.is_a?(Hash)
            skipped_count += 1
            errors << "Baris ##{idx + 1} bukan objek bahan."
            next
          end
          attrs = stringify_keys(raw_item)
          base_name = attrs['name'].to_s.strip
          if base_name.empty?
            skipped_count += 1
            errors << "Item ##{idx + 1} tidak memiliki nama bahan."
            next
          end

          # Assign unique custom ID and deduplicate name if colliding with existing library
          attrs['id'] = generate_custom_id(base_name)
          attrs['name'] = ensure_unique_name(base_name, builtin_materials + current)

          val = validate_custom_material(attrs, existing_materials: builtin_materials + current)
          if val[:valid]
            current << val[:material]
            imported_count += 1
          else
            skipped_count += 1
            errors << "#{base_name}: #{val[:errors].first}"
          end
        end

        write_all!(current) if imported_count.positive?

        {
          ok: imported_count.positive?,
          imported_count: imported_count,
          skipped_count: skipped_count,
          errors: errors,
          message: if imported_count.positive?
                     "Berhasil mengimpor #{imported_count} bahan pribadi#{skipped_count.positive? ? " (#{skipped_count} dilewati)" : ''}."
                   else
                     "Tidak ada bahan valid yang diimpor. #{errors.first}"
                   end
        }
      rescue JSON::ParserError
        { ok: false, imported_count: 0, skipped_count: 0, errors: ['Berkas JSON rusak atau tidak valid.'], message: 'Berkas JSON tidak dapat dibaca.' }
      rescue StandardError => e
        { ok: false, imported_count: 0, skipped_count: 0, errors: [e.message], message: "Gagal mengimpor pustaka: #{e.message}" }
      end

      def normalize_stored_entry(raw)
        return nil unless raw.is_a?(Hash)

        attrs = stringify_keys(raw)
        existing_id = attrs['id'].to_s.strip
        return nil if existing_id.empty?

        res = validate_custom_material(attrs, existing_id: existing_id, existing_materials: nil)
        return nil unless res[:valid]

        res[:material]
      end
      private_class_method :normalize_stored_entry

      def build_material_hash(id:, name:, category:, cat_meta:, safety_criterion:, elastic_modulus_mpa:,
                              poisson_ratio:, shear_modulus_mpa:, bending_strength_mpa:, yield_strength_mpa:,
                              ultimate_strength_mpa:, density_kg_m3:, k_def_sc1:, k_def_sc2:, source:, description:)
        {
          id: id,
          name: name,
          model_type: 'isotropic',
          group_key: 'pustaka_pribadi',
          group_label: 'Pustaka Pribadi',
          category_label: cat_meta[:label],
          safety_criterion: safety_criterion,
          elastic_modulus_mpa: elastic_modulus_mpa,
          poisson_ratio: poisson_ratio,
          shear_modulus_mpa: shear_modulus_mpa,
          bending_strength_mpa: bending_strength_mpa,
          yield_strength_mpa: yield_strength_mpa,
          ultimate_strength_mpa: ultimate_strength_mpa,
          density_kg_m3: density_kg_m3,
          category: category,
          k_def_sc1: k_def_sc1,
          k_def_sc2: k_def_sc2,
          description: description,
          durability: {
            category: category,
            k_def_sc1: k_def_sc1,
            k_def_sc2: k_def_sc2,
            description: description
          },
          source: source,
          builtin: false,
          locked: false
        }
      end
      private_class_method :build_material_hash

      def serialize_for_disk(mat)
        {
          'id' => mat[:id],
          'name' => mat[:name],
          'model_type' => mat[:model_type] || 'isotropic',
          'category' => mat[:category],
          'safety_criterion' => mat[:safety_criterion] || 'bending_strength',
          'elastic_modulus_mpa' => mat[:elastic_modulus_mpa],
          'poisson_ratio' => mat[:poisson_ratio],
          'shear_modulus_mpa' => mat[:shear_modulus_mpa],
          'bending_strength_mpa' => mat[:bending_strength_mpa],
          'yield_strength_mpa' => mat[:yield_strength_mpa] || mat[:bending_strength_mpa],
          'ultimate_strength_mpa' => mat[:ultimate_strength_mpa],
          'density_kg_m3' => mat[:density_kg_m3],
          'k_def_sc1' => mat[:k_def_sc1],
          'k_def_sc2' => mat[:k_def_sc2],
          'source' => mat[:source],
          'description' => mat[:description]
        }
      end
      private_class_method :serialize_for_disk

      def write_all!(items)
        payload = {
          'schema_version' => SCHEMA_VERSION,
          'materials' => items.map { |m| serialize_for_disk(m) }
        }
        write_json_atomically(store_path, payload)
      end
      private_class_method :write_all!

      def write_json_atomically(dest_path, payload_obj)
        dir = File.dirname(dest_path)
        FileUtils.mkdir_p(dir)
        json_bytes = JSON.pretty_generate(payload_obj).encode('UTF-8').b
        Tempfile.create(['.custom-mats-', '.json'], dir, binmode: true) do |tmp|
          tmp.write(json_bytes)
          tmp.flush
          tmp.fsync if tmp.respond_to?(:fsync)
          tmp.close
          File.rename(tmp.path, dest_path)
        end
      end
      private_class_method :write_json_atomically

      def generate_custom_id(name)
        slug = name.to_s.downcase.gsub(/[^a-z0-9]+/, '_').gsub(/\A_|_\z/, '')
        slug = 'bahan' if slug.empty?
        "custom_#{slug[0, 24]}_#{SecureRandom.hex(3)}"
      end
      private_class_method :generate_custom_id

      def ensure_unique_name(base_name, existing_list)
        candidate = base_name
        suffix = 2
        while existing_list.any? { |m| (m[:name] || m['name']).to_s.strip.casecmp?(candidate) }
          candidate = "#{base_name} (#{suffix})"
          suffix += 1
        end
        candidate
      end
      private_class_method :ensure_unique_name

      def parse_finite_float(raw)
        return nil if raw.nil?
        if raw.is_a?(Numeric)
          v = raw.to_f
          return v.finite? ? v : nil
        end

        str = raw.to_s.strip.tr(',', '.')
        return nil unless /\A[+-]?\d+(?:\.\d+)?\z/.match?(str)

        v = str.to_f
        v.finite? ? v : nil
      end
      private_class_method :parse_finite_float

      def parse_finite_float_or(raw, default_val)
        return default_val if raw.nil? || raw.to_s.strip.empty?

        parse_finite_float(raw)
      end
      private_class_method :parse_finite_float_or

      def stringify_keys(h)
        return {} unless h.is_a?(Hash)

        h.each_with_object({}) { |(k, v), acc| acc[k.to_s] = v }
      end
      private_class_method :stringify_keys
    end
  end
end
