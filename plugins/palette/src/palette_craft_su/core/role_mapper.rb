# frozen_string_literal: true

module Luciansvon
  module PaletteCraftSU
    module RoleMapper
      CORE_ROLES = %w[primary secondary accent detail].freeze
      ALL_ROLES = %w[primary secondary accent detail backing edging].freeze

      BACKING_MAX_THICKNESS_MM = 6.0
      BACKING_MIN_WIDTH_MM = 100.0
      BACKING_KEYWORD_MAX_THICKNESS_MM = 9.0
      EDGING_MAX_THICKNESS_MM = 3.5
      EDGING_MAX_WIDTH_MM = 45.0
      SLIM_LEG_MAX_WIDTH_MM = 120.0

      STRUCTURAL_PATTERN = /\b(tundan|palang|ambang|bingkai|rusuk|skor|kisi|kaki|leg|legs|rangka|frame|tiang|balok|apron|rail|beam|stretcher)\b/i
      NON_SPECIAL_SURFACE_PATTERN = /\b(top|tabletop|daun\s+meja|permukaan|bidang|tepian|inlay|veneer|penopang)\b/i
      SLIM_LEG_PATTERN = /\b(kaki|leg|legs)\b/i

      KEYWORD_RULES = [
        ['backing', /\b(backing|backpanel|back_panel|triplek|punggung|papan\s+belakang)\b/i],
        ['edging', /\b(edging|edgeband|list|lis|tepi|pinggir|tacon)\b/i],
        ['detail', /\b(detail|interior|dalam|rak|shelf|shelves|ambalan|sekat|divider)\b/i],
        ['accent', /\b(accent|aksen|highlight|handle|tarikan|knob)\b/i],
        ['secondary', /\b(secondary|sekunder|pintu|door|drawer|laci|front|muka|facade|fasad)\b/i],
        ['primary', /\b(primary|utama|carcass|korpus|bodi|body|rangka|frame|kabinet|cabinet|meja|tabletop|top\s+meja|daun\s+meja)\b/i]
      ].freeze

      DIRECTIONAL_WORDS_PATTERN = /\b(kiri|kanan|left|right|depan|belakang|front|back|rear|atas|bawah|top|bottom|tengah|center|mid|l|r)\b/
      GENERIC_BASE_NAMES = %w[
        group grup component komponen object objek part panel box mesh
      ].push('grup tanpa nama', 'komponen tanpa nama').freeze

      module_function

      def detect_explicit_role(target, detect_special: true)
        haystack = [
          field(target, 'name'),
          field(target, 'definition_name'),
          field(target, 'tag_name')
        ].join(' ').gsub(/[_-]+/, ' ')

        structural = STRUCTURAL_PATTERN.match?(haystack)
        non_special_surface = NON_SPECIAL_SURFACE_PATTERN.match?(haystack)
        dims = sorted_dims(target)
        thickness = resolve_thickness(target, dims)

        KEYWORD_RULES.each do |role, pattern|
          special = role == 'backing' || role == 'edging'
          next if special && (!detect_special || structural)
          return role if pattern.match?(haystack)
          if role == 'accent' && SLIM_LEG_PATTERN.match?(haystack) && (dims.length < 2 || dims[1] <= SLIM_LEG_MAX_WIDTH_MM)
            return 'accent'
          end
        end

        if detect_special && !structural && !non_special_surface && /\bbelakang\b/i.match?(haystack) &&
           (thickness <= 0.0 || thickness <= BACKING_KEYWORD_MAX_THICKNESS_MM)
          return 'backing'
        end

        return detect_geometric_special(dims, thickness) if detect_special && !structural && !non_special_surface

        nil
      end

      def detect_geometric_special(dims, thickness)
        if dims.length >= 2
          return 'backing' if dims[0] <= BACKING_MAX_THICKNESS_MM && dims[1] >= BACKING_MIN_WIDTH_MM
          return 'edging' if dims[0] <= EDGING_MAX_THICKNESS_MM && dims[1] <= EDGING_MAX_WIDTH_MM
        elsif thickness > 0.0
          return 'backing' if thickness <= BACKING_MAX_THICKNESS_MM
          return 'edging' if thickness <= EDGING_MAX_THICKNESS_MM
        end
        nil
      end

      def assign_roles(targets, mode: 'smart', detect_special: true, family_overrides: {})
        items = Array(targets)
        return [] if items.empty?

        clean_mode = mode.to_s == 'area_only' ? 'area_only' : 'smart'
        special_enabled = detect_special != false
        overrides = stringify_hash(family_overrides)

        families = group_similar_targets(items)
        assignments = Array.new(items.length)
        unassigned_families = []

        families.each_with_index do |family_indices, fam_idx|
          fid = "family_#{fam_idx + 1}"
          override_role = overrides[fid].to_s
          if ALL_ROLES.include?(override_role)
            family_indices.each { |idx| assignments[idx] = override_role }
            next
          end

          explicit = if clean_mode == 'smart'
                       dominant_explicit_role(items, family_indices, detect_special: special_enabled)
                     elsif special_enabled
                       dominant_geometric_special(items, family_indices)
                     end

          if explicit
            family_indices.each { |idx| assignments[idx] = explicit }
          else
            b_area = balanced_family_area(items, family_indices)
            unassigned_families << {
              fam_idx: fam_idx,
              indices: family_indices,
              first_idx: family_indices.first,
              area: b_area
            }
          end
        end

        unless unassigned_families.empty?
          ranked_families = unassigned_families.sort_by { |fam| [-fam[:area], fam[:first_idx]] }
          assign_family_area_roles(ranked_families, assignments)
        end

        family_ids = Array.new(items.length)
        families.each_with_index do |family_indices, fam_idx|
          fid = "family_#{fam_idx + 1}"
          family_indices.each { |idx| family_ids[idx] = fid }
        end

        items.each_with_index.map do |target, idx|
          role = assignments[idx] || 'primary'
          if target.is_a?(Hash)
            target.merge('role' => role, 'family_id' => family_ids[idx])
          else
            role
          end
        end
      end

      def balanced_family_area(items, family_indices)
        areas = family_indices.map { |idx| [field(items[idx], 'area_sq_m').to_f, 0.0].max }
        return 0.0 if areas.empty?

        avg_area = areas.sum / areas.length.to_f
        avg_area * Math.sqrt(areas.length)
      end

      def summarize_families(targets_with_roles)
        grouped = {}
        Array(targets_with_roles).each_with_index do |item, idx|
          fid = field(item, 'family_id').to_s
          fid = "family_#{idx + 1}" if fid.empty?
          (grouped[fid] ||= []) << item
        end

        grouped.map do |fid, members|
          areas = members.map { |m| [field(m, 'area_sq_m').to_f, 0.0].max }
          avg_area = areas.empty? ? 0.0 : areas.sum / areas.length.to_f
          first = members.first
          base = normalized_base_name(first)
          label = base.empty? ? field(first, 'name').to_s : base.split.map(&:capitalize).join(' ')
          label = field(first, 'name').to_s if label.empty?

          {
            'family_id' => fid,
            'label' => label,
            'count' => members.length,
            'role' => field(first, 'role').to_s,
            'area_sq_m' => areas.sum.round(4),
            'balanced_area' => (avg_area * Math.sqrt(members.length)).round(4),
            'locked' => members.all? { |m| !!field(m, 'locked') }
          }
        end
      end

      def group_similar_targets(items)
        n = items.length
        parent = Array.new(n) { |i| i }
        $LAST_GROUPING_COMPARISONS = 0

        find_root = lambda do |x|
          while parent[x] != x
            parent[x] = parent[parent[x]]
            x = parent[x]
          end
          x
        end

        union = lambda do |a, b|
          ra = find_root.call(a)
          rb = find_root.call(b)
          return if ra == rb

          if ra < rb
            parent[rb] = ra
          else
            parent[ra] = rb
          end
        end

        buckets = Hash.new { |hash, key| hash[key] = [] }
        items.each_with_index do |item, idx|
          definition_id = field(item, 'definition_id').to_s.strip
          buckets[[:definition_id, definition_id]] << idx unless definition_id.empty?

          base_name = normalized_base_name(item)
          buckets[[:base_name, base_name]] << idx unless base_name.empty?

          dims = sorted_dims(item)
          next unless dims.length == 3

          # Grid 16 mm; rentang per sumbu mengikuti toleransi dims_match? (±maks(2 mm, 3%)).
          # Dua dimensi yang cocok selalu berbagi bucket tanpa menyatukan semua grup.
          step = 16.0
          ranges = dims.map do |value|
            tol = [2.0, 0.03 * value].max
            ((value - tol) / step).floor..((value + tol) / step).floor
          end
          ranges[0].each do |da|
            ranges[1].each do |db|
              ranges[2].each do |dc|
                buckets[[:dims, [da, db, dc]]] << idx
              end
            end
          end
        end

        compared = {}
        buckets.each do |key, indices|
          next if indices.length < 2

          dims_bucket = key.first == :dims
          indices.each_with_index do |i, pos|
            ((pos + 1)...indices.length).each do |other|
              j = indices[other]
              next if find_root.call(i) == find_root.call(j)
              next if dims_bucket && !dims_match?(sorted_dims(items[i]), sorted_dims(items[j]))

              pair_key = i * n + j
              next if compared.key?(pair_key)

              compared[pair_key] = true
              $LAST_GROUPING_COMPARISONS += 1
              union.call(i, j) if same_family?(items[i], items[j])
            end
          end
        end

        grouped = {}
        0.upto(n - 1) do |idx|
          root = find_root.call(idx)
          (grouped[root] ||= []) << idx
        end
        grouped.values
      end

      def same_family?(a, b)
        same_definition_twins?(a, b) || geometric_twins?(a, b) || name_twins?(a, b)
      end

      def same_definition_twins?(a, b)
        def_a = field(a, 'definition_id').to_s.strip
        def_b = field(b, 'definition_id').to_s.strip
        return false if def_a.empty? || def_b.empty? || def_a != def_b

        dims_a = sorted_dims(a)
        dims_b = sorted_dims(b)
        dims_a.empty? || dims_b.empty? || dims_match?(dims_a, dims_b)
      end

      def geometric_twins?(a, b)
        dims_a = sorted_dims(a)
        dims_b = sorted_dims(b)
        return false unless dims_a.length == 3 && dims_b.length == 3
        return false unless dims_match?(dims_a, dims_b)

        area_a = field(a, 'area_sq_m').to_f
        area_b = field(b, 'area_sq_m').to_f
        if area_a > 0.0 && area_b > 0.0
          max_area = [area_a, area_b].max
          return false if (area_a - area_b).abs > [0.003, 0.05 * max_area].max
        end

        faces_a = field(a, 'face_count').to_i
        faces_b = field(b, 'face_count').to_i
        return false if faces_a > 0 && faces_b > 0 && (faces_a - faces_b).abs > 2

        true
      end

      def name_twins?(a, b)
        base_a = normalized_base_name(a)
        base_b = normalized_base_name(b)
        return false if base_a.empty? || base_b.empty? || base_a != base_b

        dims_a = sorted_dims(a)
        dims_b = sorted_dims(b)
        dims_a.empty? || dims_b.empty? || compatible_family_dims?(dims_a, dims_b)
      end

      def normalized_base_name(target)
        raw_name = field(target, 'name').to_s.strip
        def_name = field(target, 'definition_name').to_s.strip
        generic_placeholder = raw_name.empty? ||
                              raw_name.casecmp('Grup tanpa nama').zero? ||
                              raw_name.casecmp('Komponen tanpa nama').zero?
        source = generic_placeholder ? def_name : raw_name
        return '' if source.empty?

        text = source.downcase
                     .gsub(/[_\/-]+/, ' ')
                     .gsub(/#\d+/, ' ')
                     .gsub(/\(\d+\)/, ' ')
                     .gsub(/\b(copy|salinan)\b/, ' ')
                     .gsub(DIRECTIONAL_WORDS_PATTERN, ' ')
                     .gsub(/\b\d+\b/, ' ')
                     .gsub(/\s+/, ' ')
                     .strip

        return '' if text.empty? || GENERIC_BASE_NAMES.include?(text)

        text
      end

      def sorted_dims(target)
        Array(field(target, 'dims_mm')).map(&:to_f).select { |value| value > 0.0 }.sort
      end

      def resolve_thickness(target, dims)
        t = field(target, 'thickness_mm').to_f
        return t if t > 0.0

        dims.first.to_f
      end

      def dims_match?(dims_a, dims_b)
        return false unless dims_a.length == dims_b.length && !dims_a.empty?

        dims_a.each_with_index.all? do |va, idx|
          vb = dims_b[idx]
          tol = [2.0, 0.03 * [va, vb].max].max
          (va - vb).abs <= tol
        end
      end

      def compatible_family_dims?(dims_a, dims_b)
        return false if dims_a.empty? || dims_b.empty?

        thick_a = dims_a.first
        thick_b = dims_b.first
        len_a = dims_a.last
        len_b = dims_b.last

        thick_diff = (thick_a - thick_b).abs
        len_diff = (len_a - len_b).abs
        thick_diff <= [3.0, 0.35 * [thick_a, thick_b].max].max &&
          len_diff <= [10.0, 0.35 * [len_a, len_b].max].max
      end

      def dominant_explicit_role(items, family_indices, detect_special: true)
        votes = Hash.new(0)
        family_indices.each do |idx|
          role = detect_explicit_role(items[idx], detect_special: detect_special)
          votes[role] += 1 if role
        end
        return nil if votes.empty?

        priority = ALL_ROLES.each_with_index.each_with_object({}) { |(r, i), acc| acc[r] = i }
        votes.max_by { |role, count| [count, -priority.fetch(role, 99)] }.first
      end

      def dominant_geometric_special(items, family_indices)
        votes = Hash.new(0)
        family_indices.each do |idx|
          target = items[idx]
          haystack = [
            field(target, 'name'),
            field(target, 'definition_name'),
            field(target, 'tag_name')
          ].join(' ').gsub(/[_-]+/, ' ')
          next if STRUCTURAL_PATTERN.match?(haystack) || NON_SPECIAL_SURFACE_PATTERN.match?(haystack)

          dims = sorted_dims(target)
          thickness = resolve_thickness(target, dims)
          role = detect_geometric_special(dims, thickness)
          votes[role] += 1 if role
        end
        return nil if votes.empty?

        votes.max_by { |_role, count| count }.first
      end

      def summarize_roles(targets_with_roles)
        counts = ALL_ROLES.each_with_object({}) { |role, acc| acc[role] = 0 }
        Array(targets_with_roles).each do |item|
          next if field(item, 'locked')

          role = field(item, 'role').to_s
          counts[role] += 1 if counts.key?(role)
        end
        counts
      end

      def swap_slots(palette, role_a, role_b)
        a = role_a.to_s
        b = role_b.to_s
        raise ArgumentError, "Slot tidak dikenal: #{a}" unless CORE_ROLES.include?(a)
        raise ArgumentError, "Slot tidak dikenal: #{b}" unless CORE_ROLES.include?(b)

        if palette.is_a?(Array)
          copy = palette.dup
          idx_a = CORE_ROLES.index(a)
          idx_b = CORE_ROLES.index(b)
          copy[idx_a], copy[idx_b] = copy[idx_b], copy[idx_a]
          return copy
        end

        copy = palette.each_with_object({}) { |(k, v), acc| acc[k.to_s] = v.is_a?(Hash) ? v.dup : v }
        copy[a], copy[b] = copy[b], copy[a]
        copy
      end

      def assign_family_area_roles(ranked_families, assignments)
        total_area = ranked_families.sum { |fam| fam[:area] }
        total_count = ranked_families.length

        if total_area <= 0.0 || total_count <= 4
          unfilled = CORE_ROLES.reject { |role| assignments.include?(role) }
          pool = unfilled.empty? ? CORE_ROLES : unfilled
          ranked_families.each_with_index do |fam, rank|
            role = pool[[rank, pool.length - 1].min]
            fam[:indices].each { |idx| assignments[idx] = role }
          end
          return
        end

        cum_area = 0.0
        primary_assigned = assignments.include?('primary')
        secondary_assigned = assignments.include?('secondary')
        accent_assigned = assignments.include?('accent')

        ranked_families.each_with_index do |fam, pos|
          area = fam[:area]
          remaining_after = total_count - pos - 1
          ratio_before = cum_area / total_area

          role = if !primary_assigned || (ratio_before < 0.55 && remaining_after >= 3)
                   primary_assigned = true
                   'primary'
                 elsif !secondary_assigned || (ratio_before < 0.88 && remaining_after >= 2)
                   secondary_assigned = true
                   'secondary'
                 elsif !accent_assigned || (ratio_before < 0.96 && remaining_after >= 1)
                   accent_assigned = true
                   'accent'
                 else
                   'detail'
                 end

          fam[:indices].each { |idx| assignments[idx] = role }
          cum_area += area
        end
      end

      def stringify_hash(hash)
        return {} unless hash.is_a?(Hash)

        hash.each_with_object({}) { |(k, v), acc| acc[k.to_s] = v }
      end

      def field(target, key)
        return target[key] if target.is_a?(Hash) && target.key?(key)
        return target[key.to_sym] if target.is_a?(Hash) && target.key?(key.to_sym)
        return target.public_send(key) if target.respond_to?(key)

        nil
      end
    end
  end
end
