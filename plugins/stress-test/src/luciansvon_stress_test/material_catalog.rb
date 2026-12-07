# frozen_string_literal: true

require_relative 'custom_material_store'
require_relative 'solid_exporter'

module Luciansvon
  module StressTest
    # Provides reference material properties (18 locked public-standard presets),
    # persistent custom materials, durability constants, support presets, unit
    # conversion helpers (kg <-> N), and single/multi-part validation.
    module MaterialCatalog
      MAX_FORCE_N = 1_000_000.0 unless const_defined?(:MAX_FORCE_N, false)
      GRAVITY_MPS2 = 9.80665 unless const_defined?(:GRAVITY_MPS2, false)

      def self.builtin_entry(id:, name:, group_key:, group_label:, category:,
                             elastic_modulus_mpa:, poisson_ratio:, bending_strength_mpa:,
                             yield_strength_mpa: nil, ultimate_strength_mpa: nil,
                             safety_criterion: nil, density_kg_m3:, k_def_sc1:, k_def_sc2:,
                             description:, source:)
        cat_meta = CustomMaterialStore::CATEGORY_DEFAULTS.fetch(category, {})
        shear_mpa = CustomMaterialStore.compute_shear_modulus(elastic_modulus_mpa, poisson_ratio)
        y_mpa = (yield_strength_mpa || bending_strength_mpa).to_f
        u_mpa = (ultimate_strength_mpa || [bending_strength_mpa.to_f, y_mpa].max).to_f
        crit = safety_criterion || cat_meta[:safety_criterion] || 'bending_strength'
        {
          id: id,
          name: name,
          model_type: 'isotropic',
          group_key: group_key,
          group_label: group_label,
          category_label: cat_meta[:label] || category,
          safety_criterion: crit,
          elastic_modulus_mpa: elastic_modulus_mpa.to_f,
          poisson_ratio: poisson_ratio.to_f,
          shear_modulus_mpa: shear_mpa,
          bending_strength_mpa: bending_strength_mpa.to_f,
          yield_strength_mpa: y_mpa,
          ultimate_strength_mpa: u_mpa,
          density_kg_m3: density_kg_m3.to_f,
          category: category,
          k_def_sc1: k_def_sc1.to_f,
          k_def_sc2: k_def_sc2.to_f,
          description: description,
          durability: {
            category: category,
            k_def_sc1: k_def_sc1.to_f,
            k_def_sc2: k_def_sc2.to_f,
            description: description
          }.freeze,
          source: source,
          builtin: true,
          locked: true
        }.freeze
      end

      remove_const(:MATERIALS) if const_defined?(:MATERIALS, false)
      MATERIALS = [
        # --- 1. PAPAN OLAHAN (6) ---
        builtin_entry(
          id: 'multipleks_20',
          name: 'Multipleks Meranti / Standar',
          group_key: 'papan_olahan',
          group_label: 'Papan Olahan',
          category: 'engineered_wood',
          elastic_modulus_mpa: 9858.0,
          poisson_ratio: 0.35,
          bending_strength_mpa: 35.0,
          yield_strength_mpa: 35.0,
          ultimate_strength_mpa: 35.0,
          density_kg_m3: 680.0,
          k_def_sc1: 0.80,
          k_def_sc2: 1.00,
          description: 'Panel kayu lapis struktural (acuan papan uji StressTest & Inventor); rayapan sedang pada beban tetap.',
          source: 'Handbook of Finnish Plywood (EN 636 / EN 323) & Benchmark Acuan v1'
        ),
        builtin_entry(
          id: 'multipleks_sengon',
          name: 'Multipleks Sengon / Albasia',
          group_key: 'papan_olahan',
          group_label: 'Papan Olahan',
          category: 'engineered_wood',
          elastic_modulus_mpa: 5800.0,
          poisson_ratio: 0.35,
          bending_strength_mpa: 24.0,
          yield_strength_mpa: 24.0,
          ultimate_strength_mpa: 28.0,
          density_kg_m3: 480.0,
          k_def_sc1: 0.90,
          k_def_sc2: 1.20,
          description: 'Plywood ringan ekonomis berbahan kayu lunak sengon; cocok untuk kabinet ringan, tidak disarankan untuk bentang panjang tanpa tulangan.',
          source: 'Rentang umum plywood kayu lunak tropis / SNI panel kayu lapis'
        ),
        builtin_entry(
          id: 'blockboard_18',
          name: 'Papan Balok Lapis (Blockboard)',
          group_key: 'papan_olahan',
          group_label: 'Papan Olahan',
          category: 'engineered_wood',
          elastic_modulus_mpa: 7200.0,
          poisson_ratio: 0.35,
          bending_strength_mpa: 28.0,
          yield_strength_mpa: 28.0,
          ultimate_strength_mpa: 32.0,
          density_kg_m3: 540.0,
          k_def_sc1: 0.85,
          k_def_sc2: 1.10,
          description: 'Inti susunan bilah kayu apit veneer; kaku terhadap lendutan panjang pada rak dan pintu lemari tinggi.',
          source: 'Acuan umum blockboard interior (EN 636-1 / standar furnitur)'
        ),
        builtin_entry(
          id: 'mdf_18',
          name: 'Papan Serat Halus (MDF Standar)',
          group_key: 'papan_olahan',
          group_label: 'Papan Olahan',
          category: 'fibreboard',
          elastic_modulus_mpa: 2500.0,
          poisson_ratio: 0.30,
          bending_strength_mpa: 22.0,
          yield_strength_mpa: 22.0,
          ultimate_strength_mpa: 24.0,
          density_kg_m3: 750.0,
          k_def_sc1: 2.25,
          k_def_sc2: 3.00,
          description: 'MDF memiliki rayapan jangka panjang tinggi pada beban konstan dan rentan mengembang di ruangan lembap.',
          source: 'Rentang umum MDF furnitur (EN 622-5)'
        ),
        builtin_entry(
          id: 'mdf_hmr_hijau',
          name: 'MDF Hijau Tahan Lembap (HMR)',
          group_key: 'papan_olahan',
          group_label: 'Papan Olahan',
          category: 'fibreboard',
          elastic_modulus_mpa: 3200.0,
          poisson_ratio: 0.30,
          bending_strength_mpa: 26.0,
          yield_strength_mpa: 26.0,
          ultimate_strength_mpa: 30.0,
          density_kg_m3: 770.0,
          k_def_sc1: 1.50,
          k_def_sc2: 2.25,
          description: 'Papan serat berresin tahan lembap (Moisture Resistant); jauh lebih tahan lembap dibanding MDF biasa.',
          source: 'EN 622-5 MDF.H (High Moisture Resistance, Eurocode 5 Table 3.2)'
        ),
        builtin_entry(
          id: 'particle_board_18',
          name: 'Papan Partikel (Particle Board)',
          group_key: 'papan_olahan',
          group_label: 'Papan Olahan',
          category: 'fibreboard',
          elastic_modulus_mpa: 1900.0,
          poisson_ratio: 0.28,
          bending_strength_mpa: 13.0,
          yield_strength_mpa: 13.0,
          ultimate_strength_mpa: 15.0,
          density_kg_m3: 650.0,
          k_def_sc1: 2.25,
          k_def_sc2: 3.00,
          description: 'Papan serbuk/serpih kayu kelas interior P2; biaya hemat tetapi tidak kuat menahan beban bentang panjang.',
          source: 'EN 312 Tipe P2 (Papan partikel interior kering)'
        ),

        # --- 2. KAYU UTUH / SOLID (6) ---
        builtin_entry(
          id: 'kayu_jati',
          name: 'Kayu Jati (Kering Udara)',
          group_key: 'kayu_utuh',
          group_label: 'Kayu Utuh',
          category: 'solid_wood',
          elastic_modulus_mpa: 12_000.0,
          poisson_ratio: 0.35,
          bending_strength_mpa: 90.0,
          yield_strength_mpa: 90.0,
          ultimate_strength_mpa: 98.0,
          density_kg_m3: 650.0,
          k_def_sc1: 0.60,
          k_def_sc2: 0.80,
          description: 'Kayu solid jati sangat stabil dan kuat pada ruang kering dengan rayapan jangka panjang rendah.',
          source: 'Rentang umum kayu jati kering udara ~12% kadar air'
        ),
        builtin_entry(
          id: 'kayu_bengkirai',
          name: 'Kayu Bengkirai (Kelas Berat)',
          group_key: 'kayu_utuh',
          group_label: 'Kayu Utuh',
          category: 'solid_wood',
          elastic_modulus_mpa: 13_000.0,
          poisson_ratio: 0.35,
          bending_strength_mpa: 105.0,
          yield_strength_mpa: 105.0,
          ultimate_strength_mpa: 118.0,
          density_kg_m3: 850.0,
          k_def_sc1: 0.60,
          k_def_sc2: 0.80,
          description: 'Kayu konstruksi berat sangat padat, kaku, dan tangguh untuk rangka beban besar serta area luar.',
          source: 'Data sifat mekanik kayu tropis Kalimantan (kadar air kering udara)'
        ),
        builtin_entry(
          id: 'kayu_mahoni',
          name: 'Kayu Mahoni (Furnitur Solid)',
          group_key: 'kayu_utuh',
          group_label: 'Kayu Utuh',
          category: 'solid_wood',
          elastic_modulus_mpa: 10_500.0,
          poisson_ratio: 0.35,
          bending_strength_mpa: 78.0,
          yield_strength_mpa: 78.0,
          ultimate_strength_mpa: 85.0,
          density_kg_m3: 580.0,
          k_def_sc1: 0.60,
          k_def_sc2: 0.80,
          description: 'Kayu mebel bertekstur halus dan cukup stabil untuk rangka kursi, kaki meja, dan lemari.',
          source: 'Rentang umum kayu mahoni kering oven/udara (Swietenia)'
        ),
        builtin_entry(
          id: 'kayu_meranti',
          name: 'Kayu Meranti Merah',
          group_key: 'kayu_utuh',
          group_label: 'Kayu Utuh',
          category: 'solid_wood',
          elastic_modulus_mpa: 10_200.0,
          poisson_ratio: 0.35,
          bending_strength_mpa: 72.0,
          yield_strength_mpa: 72.0,
          ultimate_strength_mpa: 80.0,
          density_kg_m3: 600.0,
          k_def_sc1: 0.60,
          k_def_sc2: 0.80,
          description: 'Kayu pertukangan serbaguna dengan kekuatan sedang-baik untuk rangka interior.',
          source: 'Rentang rata-rata Shorea spp. (Red Meranti kering udara)'
        ),
        builtin_entry(
          id: 'kayu_kamper',
          name: 'Kayu Kamper / Sungkai',
          group_key: 'kayu_utuh',
          group_label: 'Kayu Utuh',
          category: 'solid_wood',
          elastic_modulus_mpa: 9800.0,
          poisson_ratio: 0.35,
          bending_strength_mpa: 65.0,
          yield_strength_mpa: 65.0,
          ultimate_strength_mpa: 72.0,
          density_kg_m3: 560.0,
          k_def_sc1: 0.60,
          k_def_sc2: 0.80,
          description: 'Kayu mebel dan kusen berwarna cerah; ringan-sedang namun cukup kokoh menahan beban.',
          source: 'Rentang umum kayu kamper/sungkai pertukangan (SNI PKKI / uji lab)'
        ),
        builtin_entry(
          id: 'kayu_pinus',
          name: 'Kayu Pinus / Jati Belanda',
          group_key: 'kayu_utuh',
          group_label: 'Kayu Utuh',
          category: 'solid_wood',
          elastic_modulus_mpa: 9200.0,
          poisson_ratio: 0.35,
          bending_strength_mpa: 62.0,
          yield_strength_mpa: 62.0,
          ultimate_strength_mpa: 68.0,
          density_kg_m3: 500.0,
          k_def_sc1: 0.60,
          k_def_sc2: 0.80,
          description: 'Kayu lunak ringan berpola serat mencolok; populer untuk rak dinding, meja ringan, dan dekorasi.',
          source: 'Rentang umum Pinus sylvestris / Radiata kering udara ~12%'
        ),

        # --- 3. LOGAM RANGKA (3) ---
        builtin_entry(
          id: 'besi_hollow_baja',
          name: 'Besi Kotak / Baja Ringan (S235)',
          group_key: 'logam_rangka',
          group_label: 'Logam Rangka',
          category: 'steel',
          elastic_modulus_mpa: 205_000.0,
          poisson_ratio: 0.30,
          bending_strength_mpa: 235.0,
          yield_strength_mpa: 235.0,
          ultimate_strength_mpa: 360.0,
          safety_criterion: 'yield_strength',
          density_kg_m3: 7850.0,
          k_def_sc1: 0.0,
          k_def_sc2: 0.0,
          description: 'Baja struktural S235 bebas rayapan pada suhu ruang; umur pakai ditentukan oleh kelelahan siklik dan cat anti-karat.',
          source: 'EN 10025-2 Baja Struktural Ringan S235'
        ),
        builtin_entry(
          id: 'stainless_304',
          name: 'Baja Tahan Karat (Stainless 304)',
          group_key: 'logam_rangka',
          group_label: 'Logam Rangka',
          category: 'steel',
          elastic_modulus_mpa: 193_000.0,
          poisson_ratio: 0.29,
          bending_strength_mpa: 205.0,
          yield_strength_mpa: 205.0,
          ultimate_strength_mpa: 515.0,
          safety_criterion: 'yield_strength',
          density_kg_m3: 7900.0,
          k_def_sc1: 0.0,
          k_def_sc2: 0.0,
          description: 'Baja nirkarat austenitik untuk meja dapur komersial, kaki furnitur tahan air, dan area lembap.',
          source: 'ASTM A240 / EN 10088-2 Stainless Steel Grade 304'
        ),
        builtin_entry(
          id: 'aluminium_6063',
          name: 'Aluminium Profil (6063-T5)',
          group_key: 'logam_rangka',
          group_label: 'Logam Rangka',
          category: 'aluminium',
          elastic_modulus_mpa: 69_000.0,
          poisson_ratio: 0.33,
          bending_strength_mpa: 145.0,
          yield_strength_mpa: 145.0,
          ultimate_strength_mpa: 185.0,
          safety_criterion: 'yield_strength',
          density_kg_m3: 2700.0,
          k_def_sc1: 0.0,
          k_def_sc2: 0.0,
          description: 'Aluminium 6063-T5 ringan dan tahan korosi untuk profil kusen dan rangka meja ringan.',
          source: 'EN 755-2 Aluminium Ekstrusi 6063-T5'
        ),

        # --- 4. KACA, BATU & AKRILIK (3) ---
        builtin_entry(
          id: 'kaca_tempered',
          name: 'Kaca Diperkuat (Tempered Glass)',
          group_key: 'kaca_batu_akrilik',
          group_label: 'Kaca, Batu & Akrilik',
          category: 'brittle_glass_stone',
          elastic_modulus_mpa: 70_000.0,
          poisson_ratio: 0.22,
          bending_strength_mpa: 120.0,
          yield_strength_mpa: 120.0,
          ultimate_strength_mpa: 120.0,
          safety_criterion: 'bending_strength',
          density_kg_m3: 2500.0,
          k_def_sc1: 0.0,
          k_def_sc2: 0.0,
          description: 'Material getas untuk daun meja kaca; sangat kaku tetapi patah mendadak tanpa melengkung permanen bila melewati batas.',
          source: 'EN 12150 Kaca Soda-Kapal Diperkuat Secara Termal'
        ),
        builtin_entry(
          id: 'batu_granit',
          name: 'Batu Granit / Marmer Meja',
          group_key: 'kaca_batu_akrilik',
          group_label: 'Kaca, Batu & Akrilik',
          category: 'brittle_glass_stone',
          elastic_modulus_mpa: 55_000.0,
          poisson_ratio: 0.25,
          bending_strength_mpa: 15.0,
          yield_strength_mpa: 15.0,
          ultimate_strength_mpa: 15.0,
          safety_criterion: 'bending_strength',
          density_kg_m3: 2700.0,
          k_def_sc1: 0.0,
          k_def_sc2: 0.0,
          description: 'Lempeng batu alam sangat kaku terhadap tekan, tetapi kuat lentur rendah sehingga perlu penopang merata.',
          source: 'ASTM C97 / C880 Rentang umum granit & marmer arsitektural'
        ),
        builtin_entry(
          id: 'akrilik_pmma',
          name: 'Akrilik Tebal (PMMA Cast)',
          group_key: 'kaca_batu_akrilik',
          group_label: 'Kaca, Batu & Akrilik',
          category: 'polymer_acrylic',
          elastic_modulus_mpa: 3000.0,
          poisson_ratio: 0.37,
          bending_strength_mpa: 60.0,
          yield_strength_mpa: 60.0,
          ultimate_strength_mpa: 72.0,
          safety_criterion: 'yield_strength',
          density_kg_m3: 1190.0,
          k_def_sc1: 1.20,
          k_def_sc2: 1.40,
          description: 'Lembaran akrilik transparan ringan dengan kelenturan tinggi dan rayapan moderat di bawah beban tetap.',
          source: 'ISO 7823-1 Lembaran Polimetil Metakrilat (PMMA)'
        )
      ].freeze

      remove_const(:DURABILITY_CONSTANTS) if const_defined?(:DURABILITY_CONSTANTS, false)
      DURABILITY_CONSTANTS = MATERIALS.each_with_object({}) do |mat, acc|
        acc[mat[:id]] = mat[:durability]
      end.freeze

      remove_const(:SUPPORT_TYPES) if const_defined?(:SUPPORT_TYPES, false)
      SUPPORT_TYPES = [
        {
          id: 'fixed_end',
          name: 'Jepit Satu Ujung',
          constraint: 'fixed'
        }.freeze
      ].freeze

      module_function

      def all_materials
        MATERIALS + CustomMaterialStore.load_all
      end

      def find_material(id)
        key = id.to_s.strip
        return nil if key.empty?

        all_materials.find { |item| item[:id] == key }
      end

      def find_support_type(id)
        key = id.to_s.strip
        SUPPORT_TYPES.find { |item| item[:id] == key }
      end

      def kg_to_n(kg)
        val = parse_force(kg)
        return nil if val.nil?

        val * GRAVITY_MPS2
      end

      def n_to_kg(force_n)
        val = parse_force(force_n)
        return nil if val.nil?

        val / GRAVITY_MPS2
      end

      def parse_force_in_unit(raw_value, unit = 'kg')
        num = parse_force(raw_value)
        return nil if num.nil?

        unit.to_s.strip.downcase == 'kg' ? (num * GRAVITY_MPS2) : num
      end

      def catalog_payload
        mats = all_materials
        durability = DURABILITY_CONSTANTS.dup
        mats.each { |m| durability[m[:id]] = m[:durability] if m[:durability] }
        {
          materials: mats.map(&:dup),
          support_types: SUPPORT_TYPES.map(&:dup),
          durability_constants: durability,
          categories: CustomMaterialStore.categories_payload
        }
      end

      def parse_force(raw_value)
        return nil if raw_value.nil?

        str = raw_value.to_s.strip.tr(',', '.')
        return nil if str.empty?
        return nil unless /\A[+-]?\d+(?:\.\d+)?\z/.match?(str)

        value = str.to_f
        return nil unless value.finite?

        value
      end

      def validate_setup(entity_result:, target_pid:, material_id:, support_type_id:, force_n:, support_pick:, load_pick:, studio_model: nil)
        errors = []
        has_studio = studio_model.is_a?(Hash) && studio_model[:vertices_mm].is_a?(Array) && !studio_model[:vertices_mm].empty?
        effective_pid = target_pid || (has_studio ? (studio_model[:target_pid] || studio_model[:part_name]) : nil)
        object_ok = (entity_result && entity_result[:ok]) || has_studio

        unless object_ok
          errors << 'Impor objek dari SketchUp atau berkas STL terlebih dahulu.'
        end

        material = find_material(material_id)
        errors << 'Pilih bahan papan yang tersedia.' if material.nil?

        support_type = find_support_type(support_type_id)
        errors << 'Pilih jenis tumpuan yang tersedia.' if support_type.nil?

        parsed_force = parse_force(force_n)
        if parsed_force.nil? || parsed_force <= 0.0 || parsed_force > MAX_FORCE_N
          errors << "Isi gaya beban berupa angka lebih dari 0 dan maksimal #{MAX_FORCE_N.to_i} N."
        end

        support_valid = valid_pick_for_target?(support_pick, effective_pid, studio_active: has_studio)
        errors << 'Tandai bidang tumpuan pada model 3D terlebih dahulu.' unless support_valid

        load_valid = valid_pick_for_target?(load_pick, effective_pid, studio_active: has_studio)
        errors << 'Tandai tepi atau bidang lokasi beban pada model 3D terlebih dahulu.' unless load_valid

        if support_valid && load_valid
          warn_msg = overlap_warning(support_pick, load_pick)
          errors << warn_msg if warn_msg
        end

        badge = if has_studio
                  dims = studio_model[:dimensions_mm] || {}
                  "#{studio_model[:part_name] || 'Model'} · #{format_force(dims[:panjang] || 0)}×#{format_force(dims[:lebar] || 0)}×#{format_force(dims[:tebal] || 0)} mm"
                else
                  entity_result&.dig(:badge_text).to_s
                end

        if errors.any?
          return {
            valid: false,
            errors: errors,
            summary: 'Masukan analisis belum lengkap.'
          }
        end

        dims_payload = if entity_result && entity_result[:ok]
                         {
                           panjang: entity_result[:panjang_mm].round(2),
                           lebar: entity_result[:lebar_mm].round(2),
                           tebal: entity_result[:tebal_mm].round(2)
                         }
                       elsif has_studio
                         d = studio_model[:dimensions_mm] || {}
                         {
                           panjang: d[:panjang].to_f.round(2),
                           lebar: d[:lebar].to_f.round(2),
                           tebal: d[:tebal].to_f.round(2)
                         }
                       else
                         { panjang: 0.0, lebar: 0.0, tebal: 0.0 }
                       end

        {
          valid: true,
          errors: [],
          summary: "Paket masukan siap untuk mesin hitung FEM: #{badge} · " \
                   "#{material[:name]} · #{support_type[:name]} (#{support_pick[:label]}) · " \
                   "#{format_force(parsed_force)} N (#{load_pick[:label]}).",
          draft_payload: {
            object_badge: badge,
            dimensions_mm: dims_payload,
            material: material,
            support: {
              type: support_type[:id],
              label: support_pick[:label],
              entity_type: support_pick[:entity_type],
              entity_pid: support_pick[:entity_pid]
            },
            load: {
              direction: '-Z',
              force_n: parsed_force,
              label: load_pick[:label],
              entity_type: load_pick[:entity_type],
              entity_pid: load_pick[:entity_pid]
            }
          }
        }
      end

      # Validates multi-part assembly inputs: active parts, per-part material overrides,
      # force range, support/load picks without same-part overlap, and graph connectivity
      # from every active part back to a supported part.
      def validate_assembly_setup(studio_model:, default_material_id:, force_n:,
                                  support_picks:, load_picks:, load_direction: '-Z',
                                  part_materials: {}, ignored_part_ids: [],
                                  joint_modes: {}, manual_joints: [],
                                  gap_tolerance_mm: 1.5, joints: nil)
        errors = []
        all_parts = extract_studio_parts(studio_model)
        if all_parts.empty?
          errors << 'Impor model perakitan dari SketchUp atau berkas STL terlebih dahulu.'
        end

        ignored_set = {}
        Array(ignored_part_ids).each do |pid|
          key = pid.to_s.strip
          ignored_set[key] = true unless key.empty?
        end

        active_parts = all_parts.reject { |p| ignored_set[p[:id]] }
        if all_parts.any? && active_parts.empty?
          errors << 'Minimal harus ada satu bagian aktif yang dianalisis (tidak semua bagian diabaikan).'
        end

        default_mat = find_material(default_material_id)
        errors << 'Pilih bahan utama yang tersedia.' if default_mat.nil?

        mat_map = part_materials.is_a?(Hash) ? part_materials : {}
        active_parts.each do |part|
          override = mat_map[part[:id]] || mat_map[part[:id].to_sym]
          next if override.nil? || (override.is_a?(String) && override.strip.empty?)

          if normalize_material(override).nil?
            errors << "Bahan pilihan untuk bagian \"#{part[:name]}\" tidak ditemukan."
          end
        end

        parsed_force = parse_force(force_n)
        s_picks = normalize_pick_list(support_picks)
        l_picks = normalize_pick_list(load_picks)
        errors << 'Tandai minimal 1 bidang tumpuan pada bagian aktif model 3D.' if s_picks.empty?
        errors << 'Tandai minimal 1 tepi atau bidang lokasi beban pada bagian aktif model 3D.' if l_picks.empty?

        explicit_loads = l_picks.map { |p| parse_force(p[:force_n] || p['force_n']) }
        any_explicit_invalid = l_picks.any? do |p|
          raw_f = p[:force_n] || p['force_n']
          next false if raw_f.nil? || raw_f.to_s.strip.empty?

          pf = parse_force(raw_f)
          pf.nil? || pf <= 0.0 || pf > MAX_FORCE_N
        end
        if any_explicit_invalid
          errors << "Isi berat setiap titik beban dengan angka lebih dari 0 dan maksimal #{MAX_FORCE_N.to_i} N."
        end

        all_explicit_positive = !l_picks.empty? && explicit_loads.all? { |f| f && f.positive? }
        effective_total_n = if all_explicit_positive
                              explicit_loads.sum
                            elsif !l_picks.empty? && explicit_loads.any? { |f| f && f.positive? }
                              fallback_each = (parsed_force && parsed_force.positive?) ? parsed_force : 0.0
                              explicit_loads.sum { |f| (f && f.positive?) ? f : fallback_each }
                            else
                              parsed_force
                            end

        if effective_total_n.nil? || effective_total_n <= 0.0 || effective_total_n > MAX_FORCE_N
          errors << "Isi gaya beban berupa angka lebih dari 0 dan maksimal #{MAX_FORCE_N.to_i} N."
        end

        valid_supports = []
        s_picks.each do |pick|
          unless pick.is_a?(Hash) && pick_has_identity_or_coords?(pick)
            errors << 'Salah satu pilihan bidang tumpuan belum lengkap.'
            next
          end

          etype = (pick[:entity_type] || pick['entity_type']).to_s
          if !etype.empty? && etype != 'Face'
            errors << 'Tumpuan harus berupa bidang (Face) pada model 3D.'
            next
          end

          pick_part_id = resolve_pick_part_id(pick, all_parts)
          if pick_part_id && ignored_set[pick_part_id]
            pname = all_parts.find { |p| p[:id] == pick_part_id }&.dig(:name) || pick_part_id
            errors << "Bidang tumpuan berada pada bagian yang diabaikan (#{pname})."
            next
          end

          valid_supports << attach_resolved_part_id(pick, resolve_pick_part_id(pick, active_parts))
        end

        valid_loads = []
        l_picks.each do |pick|
          unless pick.is_a?(Hash) && pick_has_identity_or_coords?(pick)
            errors << 'Salah satu pilihan lokasi beban belum lengkap.'
            next
          end

          pick_part_id = resolve_pick_part_id(pick, all_parts)
          if pick_part_id && ignored_set[pick_part_id]
            pname = all_parts.find { |p| p[:id] == pick_part_id }&.dig(:name) || pick_part_id
            errors << "Lokasi beban berada pada bagian yang diabaikan (#{pname})."
            next
          end

          valid_loads << attach_resolved_part_id(pick, resolve_pick_part_id(pick, active_parts))
        end

        overlap_msgs = []
        valid_supports.each do |s_pick|
          valid_loads.each do |l_pick|
            next unless picks_on_same_part?(s_pick, l_pick, active_parts)

            warn_msg = overlap_warning(s_pick, l_pick)
            overlap_msgs << warn_msg if warn_msg
          end
        end
        overlap_msgs.uniq.each { |msg| errors << msg }

        resolved_joints = []
        connectivity = nil
        if active_parts.any?
          resolved_joints = if joints.is_a?(Array)
                              SolidExporter.apply_joint_modes(joints: joints, joint_modes: joint_modes)
                            else
                              SolidExporter.detect_assembly_joints(
                                parts: active_parts,
                                tolerance_mm: gap_tolerance_mm,
                                ignored_part_ids: ignored_part_ids,
                                joint_modes: joint_modes,
                                manual_joints: manual_joints
                              )
                            end

          if valid_supports.any?
            connectivity = SolidExporter.check_assembly_connectivity(
              parts: active_parts,
              joints: resolved_joints,
              support_picks: valid_supports,
              load_picks: valid_loads,
              ignored_part_ids: ignored_part_ids
            )
            errors << connectivity[:message] unless connectivity[:connected]
          end
        end

        if errors.any?
          return {
            valid: false,
            errors: errors,
            summary: 'Masukan analisis perakitan belum lengkap.',
            joints: resolved_joints,
            connectivity: connectivity
          }
        end

        {
          valid: true,
          errors: [],
          summary: "Paket perakitan siap untuk mesin hitung FEM: #{active_parts.length} bagian aktif · " \
                   "#{resolved_joints.length} sambungan · #{valid_supports.length} tumpuan · " \
                   "#{format_force(effective_total_n)} N (#{valid_loads.length} beban).",
          joints: resolved_joints,
          connectivity: connectivity,
          active_parts_count: active_parts.length,
          draft_payload: {
            is_assembly: active_parts.length > 1,
            active_parts_count: active_parts.length,
            default_material: default_mat,
            load_direction: load_direction,
            force_n: effective_total_n,
            support_count: valid_supports.length,
            load_count: valid_loads.length,
            joint_count: resolved_joints.length
          }
        }
      end

      def overlap_warning(support_pick, load_pick)
        return nil unless support_pick.is_a?(Hash) && load_pick.is_a?(Hash)

        s_part = (support_pick[:part_id] || support_pick['part_id']).to_s.strip
        l_part = (load_pick[:part_id] || load_pick['part_id']).to_s.strip
        return nil if !s_part.empty? && !l_part.empty? && s_part != l_part

        s_type = (support_pick[:entity_type] || support_pick['entity_type']).to_s
        l_type = (load_pick[:entity_type] || load_pick['entity_type']).to_s
        s_pid = (support_pick[:entity_pid] || support_pick['entity_pid']).to_s
        l_pid = (load_pick[:entity_pid] || load_pick['entity_pid']).to_s

        if s_type == l_type && !s_pid.empty? && s_pid == l_pid
          return 'Lokasi gaya beban tidak boleh sama persis dengan bidang tumpuan jepit.'
        end

        return nil unless regions_overlap?(support_pick, load_pick)

        'Lokasi beban menempel di atas bidang tumpuan jepit yang sama sehingga model terkunci (reaksi 100%). Pilih tepi atau sisi di ujung yang berlawanan.'
      end

      def regions_overlap?(support_pick, load_pick)
        return false unless support_pick.is_a?(Hash) && load_pick.is_a?(Hash)

        s_poly = extract_pick_points_mm(support_pick, key: :polygon_mm)
        return false if s_poly.nil? || s_poly.length < 3

        s_norm = support_pick[:plane_normal] || support_pick['plane_normal']
        return false unless s_norm.is_a?(Array) && s_norm.length >= 3

        nx, ny, nz = s_norm[0].to_f, s_norm[1].to_f, s_norm[2].to_f
        nlen = Math.sqrt(nx * nx + ny * ny + nz * nz)
        return false if nlen < 1e-9

        nx /= nlen
        ny /= nlen
        nz /= nlen
        origin = s_poly.first

        l_pts = extract_pick_points_mm(load_pick, key: :segment_mm) || extract_pick_points_mm(load_pick, key: :polygon_mm)
        return false if l_pts.nil? || l_pts.empty?

        # Every point of the load segment/face must lie directly on the support plane
        # and inside the expanded support bounding box to be fully pinned to fixed DOFs.
        on_plane = l_pts.all? do |pt|
          dx = pt[0].to_f - origin[0].to_f
          dy = pt[1].to_f - origin[1].to_f
          dz = pt[2].to_f - origin[2].to_f
          (dx * nx + dy * ny + dz * nz).abs <= 0.05
        end
        return false unless on_plane

        xs = s_poly.map { |p| p[0].to_f }
        ys = s_poly.map { |p| p[1].to_f }
        zs = s_poly.map { |p| p[2].to_f }
        margin = 0.5
        l_pts.all? do |pt|
          pt[0].to_f >= xs.min - margin && pt[0].to_f <= xs.max + margin &&
            pt[1].to_f >= ys.min - margin && pt[1].to_f <= ys.max + margin &&
            pt[2].to_f >= zs.min - margin && pt[2].to_f <= zs.max + margin
        end
      end

      def extract_pick_points_mm(pick, key:)
        pts = pick[key] || pick[key.to_s] || pick[:world_points_mm] || pick['world_points_mm']
        return nil unless pts.is_a?(Array) && !pts.empty?

        pts.map { |p| [p[0].to_f, p[1].to_f, p[2].to_f] }
      end
      private_class_method :extract_pick_points_mm

      def build_analysis_request(exported:, material:, force_n:, load_direction: '-Z', case_id: nil,
                                 gravity: nil, mesh_options: nil, solver_options: nil, lifetime_options: nil,
                                 grain_direction: nil)
        mat = normalize_material(material)
        raise ArgumentError, 'Material tidak ditemukan.' if mat.nil?

        force = force_n.to_f
        raise ArgumentError, 'Beban (N) harus lebih besar dari 0.' unless force.finite? && force.positive?

        support = exported.fetch(:support)
        load = exported.fetch(:load)
        explicit_single_f = load[:force_n] || load['force_n']
        effective_force = (explicit_single_f && explicit_single_f.to_f.positive?) ? explicit_single_f.to_f : force

        cmd = {
          'operation' => 'analyze_stress',
          'geometry' => {
            'vertices_mm' => exported[:vertices_mm],
            'triangles' => exported[:triangles],
            'part_name' => exported[:part_name]
          },
          'material' => serialize_material_payload(mat, grain_direction: grain_direction),
          'constraints' => [build_constraint_entry(support, fallback_suffix: '1', include_part_id: false)],
          'loads' => [
            build_load_entry(
              load,
              force: effective_force,
              load_direction: load[:load_direction] || load['load_direction'] || load[:direction] || load['direction'] || load_direction,
              fallback_suffix: '1',
              include_part_id: false
            )
          ]
        }

        append_optional_solver_fields!(
          cmd,
          case_id: case_id,
          gravity: gravity,
          mesh_options: mesh_options,
          solver_options: solver_options,
          lifetime_options: lifetime_options
        )
        cmd
      end

      # Builds a multi-part assembly FEM solver request with per-part material overrides,
      # detected/manual joints, multi-support constraints, evenly split (or directional)
      # load entries, and optional lifetime options.
      def build_assembly_analysis_request(exported:, material: nil, default_material: nil, default_material_id: nil,
                                          force_n:, load_direction: '-Z', part_materials: nil,
                                          support_picks: nil, load_picks: nil, joints: nil,
                                          case_id: nil, gravity: nil, mesh_options: nil,
                                          solver_options: nil, lifetime_options: nil,
                                          grain_direction: nil)
        default_mat = normalize_material(material || default_material || default_material_id)
        raise ArgumentError, 'Material utama tidak ditemukan.' if default_mat.nil?

        raw_loads = normalize_pick_list(
          load_picks || exported[:loads] || exported['loads'] || exported[:load] || exported['load']
        )
        raise ArgumentError, 'Minimal 1 beban harus tersedia.' if raw_loads.empty?

        explicit_sum = raw_loads.sum { |ld| (ld[:force_n] || ld['force_n']).to_f }
        all_explicit = raw_loads.all? { |ld| (ld[:force_n] || ld['force_n']).to_f.positive? }
        force = force_n.to_f
        force = explicit_sum if (!force.finite? || force <= 0.0) && all_explicit
        raise ArgumentError, 'Beban (N) harus lebih besar dari 0.' unless force.finite? && force.positive?

        mat_overrides = part_materials.is_a?(Hash) ? part_materials : {}
        raw_parts = exported[:parts] || exported['parts'] || []
        if raw_parts.empty?
          raw_parts = [
            {
              id: 'part-1',
              name: (exported[:part_name] || exported['part_name'] || 'Komponen').to_s,
              vertices_mm: exported[:vertices_mm] || exported['vertices_mm'] || [],
              triangles: exported[:triangles] || exported['triangles'] || []
            }
          ]
        end

        parts_payload = raw_parts.each_with_index.map do |part, idx|
          p_id = (part[:id] || part['id'] || "part-#{idx + 1}").to_s
          p_name = (part[:name] || part['name'] || p_id).to_s
          p_geom = part[:geometry] || part['geometry']
          p_verts = if p_geom.is_a?(Hash)
                      p_geom[:vertices_mm] || p_geom['vertices_mm'] || []
                    else
                      part[:vertices_mm] || part['vertices_mm'] || []
                    end
          p_tris = if p_geom.is_a?(Hash)
                     p_geom[:triangles] || p_geom['triangles'] || []
                   else
                     part[:triangles] || part['triangles'] || []
                   end

          raw_override = mat_overrides[p_id] || mat_overrides[p_id.to_sym] ||
                         part[:material] || part['material']
          p_mat = if raw_override.nil? || (raw_override.is_a?(String) && raw_override.strip.empty?)
                    default_mat
                  else
                    normalize_material(raw_override)
                  end
          raise ArgumentError, "Material untuk bagian \"#{p_name}\" tidak ditemukan." if p_mat.nil?

          {
            'id' => p_id,
            'name' => p_name,
            'geometry' => {
              'vertices_mm' => p_verts,
              'triangles' => p_tris,
              'part_name' => p_name
            },
            'material' => serialize_material_payload(p_mat, grain_direction: grain_direction)
          }
        end

        top_verts = exported[:vertices_mm] || exported['vertices_mm']
        top_tris = exported[:triangles] || exported['triangles']
        top_geometry = if top_verts.is_a?(Array) && !top_verts.empty? && top_tris.is_a?(Array) && !top_tris.empty?
                         {
                           'vertices_mm' => top_verts,
                           'triangles' => top_tris,
                           'part_name' => (exported[:part_name] || exported['part_name'] || parts_payload.first['name']).to_s
                         }
                       else
                         parts_payload.first['geometry']
                       end

        raw_supports = normalize_pick_list(
          support_picks || exported[:supports] || exported['supports'] || exported[:support] || exported['support']
        )
        raise ArgumentError, 'Minimal 1 tumpuan harus tersedia.' if raw_supports.empty?

        constraints_payload = raw_supports.each_with_index.map do |sup, idx|
          build_constraint_entry(sup, fallback_suffix: (idx + 1).to_s, include_part_id: true, idx_prefix: raw_supports.length > 1 ? "#{idx + 1}-" : '')
        end

        explicit_values = raw_loads.map do |ld|
          explicit_f = ld[:force_n] || ld['force_n']
          (explicit_f && explicit_f.to_f.positive?) ? explicit_f.to_f : nil
        end

        fallback_missing = if explicit_values.none?
                             force / raw_loads.length.to_f
                           else
                             missing_count = explicit_values.count(nil)
                             if missing_count.positive?
                               explicit_pos_sum = explicit_values.compact.sum
                               force > explicit_pos_sum ? [(force - explicit_pos_sum) / missing_count.to_f, 196.13].max : 196.13
                             else
                               0.0
                             end
                           end

        loads_payload = raw_loads.each_with_index.map do |ld, idx|
          entry_force = explicit_values[idx] || fallback_missing
          entry_dir = ld[:load_direction] || ld['load_direction'] || ld[:direction] || ld['direction'] || load_direction
          build_load_entry(
            ld,
            force: entry_force,
            load_direction: entry_dir,
            fallback_suffix: (idx + 1).to_s,
            include_part_id: true,
            idx_prefix: raw_loads.length > 1 ? "#{idx + 1}-" : ''
          )
        end

        raw_joints = joints || exported[:joints] || exported['joints'] || []
        joints_payload = Array(raw_joints).each_with_index.map do |j, idx|
          {
            'id' => (j[:id] || j['id'] || "joint-#{idx + 1}").to_s,
            'part_a_id' => (j[:part_a_id] || j['part_a_id']).to_s,
            'part_b_id' => (j[:part_b_id] || j['part_b_id']).to_s,
            'mode' => ((j[:mode] || j['mode'] || 'bonded').to_s.strip.empty? ? 'bonded' : (j[:mode] || j['mode']).to_s.strip),
            'contact_points_mm' => j[:contact_points_mm] || j['contact_points_mm'] || [],
            'contact_normal' => j[:contact_normal] || j['contact_normal'] || [0.0, 0.0, 1.0],
            'area_mm2' => (j[:area_mm2] || j['area_mm2'] || 0.0).to_f,
            'gap_mm' => (j[:gap_mm] || j['gap_mm'] || 0.0).to_f,
            'tolerance_mm' => (j[:tolerance_mm] || j['tolerance_mm'] || 1.5).to_f
          }
        end

        cmd = {
          'operation' => 'analyze_stress',
          'geometry' => top_geometry,
          'material' => serialize_material_payload(default_mat, grain_direction: grain_direction),
          'parts' => parts_payload,
          'joints' => joints_payload,
          'constraints' => constraints_payload,
          'loads' => loads_payload
        }

        append_optional_solver_fields!(
          cmd,
          case_id: case_id,
          gravity: gravity,
          mesh_options: mesh_options,
          solver_options: solver_options,
          lifetime_options: lifetime_options
        )
        cmd
      end

      def serialize_material_payload(mat, grain_direction: nil)
        eff_strength = CustomMaterialStore.effective_strength_mpa(mat)
        ult_val = (mat[:ultimate_strength_mpa] || mat['ultimate_strength_mpa'])
        cat_val = (mat[:category] || mat['category'])&.to_s
        k1 = mat[:k_def_sc1] || mat['k_def_sc1']
        k2 = mat[:k_def_sc2] || mat['k_def_sc2']

        payload = {
          'id' => (mat[:id] || mat['id']).to_s,
          'name' => (mat[:name] || mat['name']).to_s,
          'elastic_modulus_mpa' => (mat[:elastic_modulus_mpa] || mat['elastic_modulus_mpa']).to_f,
          'poisson_ratio' => (mat[:poisson_ratio] || mat['poisson_ratio']).to_f,
          'bending_strength_mpa' => eff_strength.positive? ? eff_strength : (mat[:bending_strength_mpa] || mat['bending_strength_mpa']).to_f,
          'density_kg_m3' => (mat[:density_kg_m3] || mat['density_kg_m3'])&.to_f
        }
        payload['category'] = cat_val unless cat_val.nil? || cat_val.empty?
        payload['k_def_sc1'] = k1.to_f unless k1.nil?
        payload['k_def_sc2'] = k2.to_f unless k2.nil?
        payload['ultimate_strength_mpa'] = ult_val.to_f unless ult_val.nil?
        grain_str = grain_direction.to_s.strip.downcase
        if %w[solid_wood kayu_solid].include?(cat_val.to_s.downcase) && %w[auto x y z].include?(grain_str)
          payload['grain_direction'] = grain_str
        end
        payload
      end
      private_class_method :serialize_material_payload

      def build_recompute_lifetime_request(material:, min_safety_factor:, max_displacement_mm:, joints: [], lifetime_options: nil)
        mat = normalize_material(material) || find_material('multipleks_20')
        req = {
          'operation' => 'recompute_lifetime',
          'material' => serialize_material_payload(mat),
          'min_safety_factor' => min_safety_factor.to_f,
          'max_displacement_mm' => max_displacement_mm.to_f,
          'joints' => Array(joints).each_with_index.map do |j, idx|
            {
              'id' => (j[:id] || j['id'] || "joint-#{idx + 1}").to_s,
              'part_a_id' => (j[:part_a_id] || j['part_a_id']).to_s,
              'part_b_id' => (j[:part_b_id] || j['part_b_id']).to_s,
              'mode' => (j[:mode] || j['mode'] || 'bonded').to_s,
              'tolerance_mm' => (j[:tolerance_mm] || j['tolerance_mm'] || 1.5).to_f
            }
          end
        }
        normalized_lt = normalize_lifetime_options(lifetime_options)
        req['lifetime_options'] = normalized_lt unless normalized_lt.nil?
        req
      end

      def build_constraint_entry(support, fallback_suffix:, include_part_id:, idx_prefix: '')
        pid = (support[:entity_pid] || support['entity_pid']).to_s
        suffix = pid.empty? ? fallback_suffix : pid
        entry = {
          'id' => "support-#{idx_prefix}#{suffix}",
          'constraint_type' => 'fixed',
          'label' => support[:label] || support['label'],
          'polygon_mm' => support[:polygon_mm] || support['polygon_mm'],
          'holes_mm' => support[:holes_mm] || support['holes_mm'] || [],
          'plane_normal' => support[:plane_normal] || support['plane_normal']
        }
        if include_part_id
          part_id = (support[:part_id] || support['part_id']).to_s.strip
          entry['part_id'] = part_id unless part_id.empty?
        end
        entry
      end
      private_class_method :build_constraint_entry

      def build_load_entry(load, force:, load_direction:, fallback_suffix:, include_part_id:, idx_prefix: '')
        pid = (load[:entity_pid] || load['entity_pid']).to_s
        suffix = pid.empty? ? fallback_suffix : pid
        entity_type = (load[:entity_type] || load['entity_type']).to_s
        plane_normal = load[:plane_normal] || load['plane_normal']
        dir_vector = resolve_load_direction(load_direction, plane_normal)

        entry = {
          'id' => "load-#{idx_prefix}#{suffix}",
          'entity_type' => entity_type,
          'label' => load[:label] || load['label'],
          'force_n' => force,
          'direction_vector' => dir_vector
        }
        if entity_type == 'Edge'
          entry['segment_mm'] = load[:segment_mm] || load['segment_mm']
        else
          entry['polygon_mm'] = load[:polygon_mm] || load['polygon_mm']
          entry['holes_mm'] = load[:holes_mm] || load['holes_mm'] || []
          entry['plane_normal'] = plane_normal
        end
        if include_part_id
          part_id = (load[:part_id] || load['part_id']).to_s.strip
          entry['part_id'] = part_id unless part_id.empty?
        end
        entry
      end
      private_class_method :build_load_entry

      def append_optional_solver_fields!(cmd, case_id:, gravity:, mesh_options:, solver_options:, lifetime_options:)
        cmd['case_id'] = case_id unless case_id.nil? || case_id.to_s.strip.empty?
        cmd['solver_dir'] = SolverInstaller.solver_dir if defined?(SolverInstaller)
        cmd['gravity'] = gravity unless gravity.nil?
        cmd['mesh_options'] = mesh_options unless mesh_options.nil?
        cmd['solver_options'] = solver_options unless solver_options.nil?

        normalized_lt = normalize_lifetime_options(lifetime_options)
        cmd['lifetime_options'] = normalized_lt unless normalized_lt.nil?
      end
      private_class_method :append_optional_solver_fields!

      def normalize_lifetime_options(raw)
        return nil unless raw.is_a?(Hash) && !raw.empty?

        usage_mode = (raw['usage_mode'] || raw[:usage_mode] || 'cyclic').to_s.strip
        usage_mode = 'cyclic' if usage_mode.empty?

        env = (raw['environment'] || raw[:environment] || 'dry_ac').to_s.strip
        env = 'dry_ac' if env.empty?

        cycles_raw = raw['cycles_per_day'] || raw[:cycles_per_day]
        horizon_raw = raw['horizon_years'] || raw[:horizon_years]

        {
          'usage_mode' => usage_mode,
          'cycles_per_day' => preserve_integer_or_float(cycles_raw, 25),
          'environment' => env,
          'horizon_years' => preserve_integer_or_float(horizon_raw, 10)
        }
      end
      private_class_method :normalize_lifetime_options

      def preserve_integer_or_float(val, default)
        return default if val.nil?

        num = val.to_f
        return default unless num.finite?

        int_val = num.to_i
        num == int_val.to_f ? int_val : num
      end
      private_class_method :preserve_integer_or_float

      def extract_studio_parts(studio_model)
        return [] unless studio_model.is_a?(Hash)

        raw_parts = studio_model[:parts] || studio_model['parts']
        if raw_parts.is_a?(Array) && !raw_parts.empty?
          return raw_parts.each_with_index.map do |p, idx|
            {
              id: (p[:id] || p['id'] || "part-#{idx + 1}").to_s,
              pid: p[:pid] || p['pid'],
              name: (p[:name] || p['name'] || "Bagian #{idx + 1}").to_s,
              vertices_mm: p[:vertices_mm] || p['vertices_mm'] || [],
              triangles: p[:triangles] || p['triangles'] || [],
              bbox_mm: p[:bbox_mm] || p['bbox_mm'],
              pickable_faces: p[:pickable_faces] || p['pickable_faces'] || [],
              pickable_edges: p[:pickable_edges] || p['pickable_edges'] || []
            }
          end
        end

        verts = studio_model[:vertices_mm] || studio_model['vertices_mm']
        return [] unless verts.is_a?(Array) && !verts.empty?

        [
          {
            id: 'part-1',
            pid: studio_model[:target_pid] || studio_model['target_pid'],
            name: (studio_model[:part_name] || studio_model['part_name'] || 'Komponen').to_s,
            vertices_mm: verts,
            triangles: studio_model[:triangles] || studio_model['triangles'] || [],
            bbox_mm: studio_model[:bbox_mm] || studio_model['bbox_mm'],
            pickable_faces: studio_model[:pickable_faces] || studio_model['pickable_faces'] || [],
            pickable_edges: studio_model[:pickable_edges] || studio_model['pickable_edges'] || []
          }
        ]
      end
      private_class_method :extract_studio_parts

      def normalize_pick_list(raw)
        if raw.is_a?(Array)
          raw.compact
        elsif raw.is_a?(Hash)
          [raw]
        else
          []
        end
      end
      private_class_method :normalize_pick_list

      def pick_has_identity_or_coords?(pick)
        pid_ok = !(pick[:entity_pid] || pick['entity_pid']).to_s.strip.empty?
        pts_ok = (pick[:polygon_mm] || pick['polygon_mm'] || pick[:segment_mm] || pick['segment_mm'] ||
                  pick[:world_points_mm] || pick['world_points_mm']).is_a?(Array)
        pid_ok || pts_ok
      end
      private_class_method :pick_has_identity_or_coords?

      def resolve_pick_part_id(pick, parts)
        return nil unless pick.is_a?(Hash)

        explicit = (pick[:part_id] || pick['part_id']).to_s.strip
        return explicit unless explicit.empty?

        owner_pid = pick[:owner_pid] || pick['owner_pid']
        if !owner_pid.nil? && !owner_pid.to_s.strip.empty?
          by_pid = parts.find { |p| p[:pid].to_s == owner_pid.to_s }
          return by_pid[:id] if by_pid
        end

        entity_pid = (pick[:entity_pid] || pick['entity_pid']).to_s.strip
        pick_id = (pick[:id] || pick['id']).to_s.strip
        unless entity_pid.empty? && pick_id.empty?
          matched = parts.find do |p|
            faces = p[:pickable_faces] || []
            edges = p[:pickable_edges] || []
            faces.any? { |f| (!pick_id.empty? && (f[:id] || f['id']).to_s == pick_id) || (!entity_pid.empty? && (f[:entity_pid] || f['entity_pid']).to_s == entity_pid) } ||
              edges.any? { |e| (!pick_id.empty? && (e[:id] || e['id']).to_s == pick_id) || (!entity_pid.empty? && (e[:entity_pid] || e['entity_pid']).to_s == entity_pid) }
          end
          return matched[:id] if matched
        end

        parts.length == 1 ? parts[0][:id] : nil
      end
      private_class_method :resolve_pick_part_id

      def attach_resolved_part_id(pick, part_id)
        return pick if part_id.nil? || part_id.empty?

        existing = (pick[:part_id] || pick['part_id']).to_s.strip
        return pick unless existing.empty?

        pick.merge(part_id: part_id)
      end
      private_class_method :attach_resolved_part_id

      def picks_on_same_part?(s_pick, l_pick, active_parts)
        s_part = (s_pick[:part_id] || s_pick['part_id']).to_s.strip
        l_part = (l_pick[:part_id] || l_pick['part_id']).to_s.strip
        return s_part == l_part if !s_part.empty? && !l_part.empty?

        return true if active_parts.length <= 1

        s_owner = (s_pick[:owner_pid] || s_pick['owner_pid']).to_s
        l_owner = (l_pick[:owner_pid] || l_pick['owner_pid']).to_s
        !s_owner.empty? && s_owner == l_owner
      end
      private_class_method :picks_on_same_part?

      def normalize_material(material)
        return find_material(material) if material.is_a?(String) || material.is_a?(Symbol)
        return material if material.is_a?(Hash)

        nil
      end
      private_class_method :normalize_material

      def resolve_load_direction(load_direction, face_normal)
        case load_direction.to_s.strip.upcase
        when '-Z' then [0.0, 0.0, -1.0]
        when '+Z', 'Z' then [0.0, 0.0, 1.0]
        when '-X' then [-1.0, 0.0, 0.0]
        when '+X', 'X' then [1.0, 0.0, 0.0]
        when '-Y' then [0.0, -1.0, 0.0]
        when '+Y', 'Y' then [0.0, 1.0, 0.0]
        when 'NORMAL', 'INWARD'
          if face_normal.is_a?(Array) && face_normal.length >= 3
            n = face_normal.map { |v| -v.to_f }
            len = Math.sqrt(n[0]**2 + n[1]**2 + n[2]**2)
            return len > 1e-12 ? n.map { |v| v / len } : [0.0, 0.0, -1.0]
          end
          [0.0, 0.0, -1.0]
        else
          [0.0, 0.0, -1.0]
        end
      end
      private_class_method :resolve_load_direction

      def valid_pick_for_target?(pick, target_pid, studio_active: false)
        return false unless pick.is_a?(Hash)

        pid_present = !(pick[:entity_pid] || pick['entity_pid']).to_s.strip.empty?
        return false unless pid_present
        return true if studio_active && (pick[:source] == 'studio' || pick['source'] == 'studio' || pick[:owner_pid] == target_pid)

        !target_pid.nil? && pick[:owner_pid] == target_pid
      end
      private_class_method :valid_pick_for_target?

      def format_force(value)
        num = value.to_f
        return format('%.4g', num) if num.abs < 1.0

        rounded = num.round(2)
        format('%.2f', rounded).sub(/0+\z/, '').sub(/\.\z/, '')
      end
      private_class_method :format_force
    end
  end
end
