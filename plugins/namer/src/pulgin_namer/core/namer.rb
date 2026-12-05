# frozen_string_literal: true

# Structured naming, sequential barcode scanner, pattern batch rename, and drop-to-surface actions.
module PulginNamer
  module Core
    module Namer
      MAX_NAME_LENGTH = 80

      module_function

      def valid_name?(raw_name)
        name = raw_name.to_s.strip
        !name.empty? && name.length <= MAX_NAME_LENGTH && !name.include?("\0")
      end

      def rename_entity(model, entity, new_name, manage_operation: true, rename_definition: false)
        return { ok: false, error: 'not_found', message: 'Objek tidak ditemukan atau sudah dihapus.' } unless entity && entity.valid?
        return { ok: false, error: 'invalid_target', message: 'Objek ini tidak mendukung penamaan.' } unless entity.respond_to?(:name=)
        if entity.respond_to?(:locked?) && entity.locked?
          return { ok: false, error: 'group_locked', message: 'Grup terkunci. Buka kunci di SketchUp terlebih dahulu.' }
        end

        clean_name = new_name.to_s.strip
        unless valid_name?(clean_name)
          return {
            ok: false,
            error: 'invalid_arguments',
            message: "Nama harus berisi 1 sampai #{MAX_NAME_LENGTH} karakter."
          }
        end

        old_name = entity.name.to_s
        run_operation(model, 'Sket Namer: Ganti Nama', manage_operation) do
          entity.name = clean_name
          if rename_definition && entity.is_a?(Sketchup::ComponentInstance) && entity.definition
            entity.definition.name = clean_name
          end
        end

        {
          ok: true,
          id: entity.respond_to?(:persistent_id) ? entity.persistent_id.to_s : entity.entityID.to_s,
          old_name: old_name,
          name: clean_name
        }
      end

      def drop_to_surface(model, entity, instance_path: nil, manage_operation: true)
        return { ok: false, error: 'not_found', message: 'Objek tidak ditemukan.' } unless entity && entity.valid?
        return { ok: false, error: 'invalid_target', message: 'Objek ini tidak bisa digeser.' } unless entity.respond_to?(:transform!)
        if entity.respond_to?(:locked?) && entity.locked?
          return { ok: false, error: 'group_locked', message: 'Grup terkunci. Buka kunci sebelum menjatuhkan objek.' }
        end

        info = Inspector.drop_distance_info(model, entity, instance_path: instance_path)
        unless info
          return { ok: false, error: 'empty_geometry', message: 'Objek tidak memiliki geometri untuk dihitung.' }
        end

        if info[:status] == :grounded
          return { ok: true, moved: false, gap_mm: 0.0, status: 'grounded', message: 'Objek sudah menempel rapi.' }
        end

        dz = info[:status] == :floating ? -info[:gap_in] : info[:gap_in]
        world_vec = Geom::Vector3d.new(0.0, 0.0, dz)
        nodes = instance_path.respond_to?(:to_a) ? instance_path.to_a : Array(instance_path)
        local_vec = if nodes.length > 1
                      parent_tr = Core::Inspector.path_transformation(nodes[0...-1])
                      sx, sy, sz = Core::Inspector.scale_factors(parent_tr)
                      if sx < 1e-9 || sy < 1e-9 || sz < 1e-9
                        return {
                          ok: false,
                          error: 'invalid_target',
                          message: 'Transformasi grup induk memiliki skala nol sehingga objek tidak bisa digeser.'
                        }
                      end
                      begin
                        world_vec.transform(parent_tr.inverse)
                      rescue StandardError
                        return {
                          ok: false,
                          error: 'invalid_target',
                          message: 'Transformasi grup induk tidak valid sehingga objek tidak bisa digeser.'
                        }
                      end
                    else
                      world_vec
                    end

        run_operation(model, 'Sket Namer: Jatuhkan ke Permukaan', manage_operation) do
          entity.transform!(Geom::Transformation.translation(local_vec))
        end

        {
          ok: true,
          moved: true,
          gap_mm: info[:gap_mm],
          status: info[:status].to_s,
          message: "Objek digeser #{info[:gap_mm]} mm agar menempel ke permukaan."
        }
      end

      def format_sequence(prefix, index, digits = 2)
        clean_prefix = prefix.to_s
        safe_digits = [[digits.to_i, 1].max, 6].min
        format('%s%0*d', clean_prefix, safe_digits, index.to_i)
      end

      def format_pattern(pattern, entity_info:, category: '', index: 1, digits: 2)
        tpl = pattern.to_s.strip
        tpl = '[Kategori]_[PxLxT]_[Urut]' if tpl.empty?

        w_mm = entity_info[:width_mm].to_f.round
        d_mm = entity_info[:depth_mm].to_f.round
        h_mm = entity_info[:height_mm].to_f.round
        dims_text = "#{w_mm}x#{d_mm}x#{h_mm}"
        seq_text = format('%0*d', [[digits.to_i, 1].max, 6].min, index.to_i)
        cat_text = category.to_s.strip
        cat_text = 'Objek' if cat_text.empty?
        mat_text = entity_info[:material].to_s.strip
        mat_text = 'Polos' if mat_text.empty?

        result = tpl.dup
        result.gsub!(/\[(?:Kategori|Category)\]/i, cat_text)
        result.gsub!(/\[(?:PxLxT|WxDxH)\]/i, dims_text)
        result.gsub!(/\[(?:P|W)\]/i, w_mm.to_s)
        result.gsub!(/\[(?:L|D)\]/i, d_mm.to_s)
        result.gsub!(/\[(?:T|H)\]/i, h_mm.to_s)
        result.gsub!(/\[(?:Urut|Seq)\]/i, seq_text)
        result.gsub!(/\[(?:Bahan|Material)\]/i, mat_text)
        result.gsub(/\s+/, ' ').strip[0, MAX_NAME_LENGTH]
      end

      def preview_batch_rename(targets, pattern:, category: '', start_index: 1, digits: 2)
        idx = start_index.to_i
        targets.each_with_index.map do |(entity, path), offset|
          info = Inspector.inspect_entity(entity, instance_path: path)
          proposed = format_pattern(
            pattern,
            entity_info: info,
            category: category,
            index: idx + offset,
            digits: digits
          )
          {
            id: info[:id],
            path: info[:path],
            old_name: info[:name],
            new_name: proposed,
            locked: info[:locked]
          }
        end
      end

      def apply_batch_rename(model, targets, pattern:, category: '', start_index: 1, digits: 2, manage_operation: true)
        return { ok: false, error: 'invalid_arguments', message: 'Pilih minimal satu grup atau komponen.' } if targets.empty?

        renamed = []
        skipped_locked = []
        idx = start_index.to_i

        run_operation(model, 'Sket Namer: Penamaan Massal', manage_operation) do
          targets.each do |entity, path|
            next unless entity && entity.valid? && entity.respond_to?(:name=)

            info = Inspector.inspect_entity(entity, instance_path: path)
            if info[:locked]
              skipped_locked << { id: info[:id], path: info[:path], name: info[:name] }
              next
            end

            proposed = format_pattern(
              pattern,
              entity_info: info,
              category: category,
              index: idx,
              digits: digits
            )
            next unless valid_name?(proposed)

            entity.name = proposed
            renamed << {
              id: info[:id],
              path: info[:path],
              old_name: info[:name],
              name: proposed
            }
            idx += 1
          end
        end

        {
          ok: true,
          renamed_count: renamed.length,
          skipped_locked_count: skipped_locked.length,
          renamed: renamed,
          skipped_locked: skipped_locked
        }
      end

      def run_operation(model, label, manage_operation)
        return yield unless manage_operation && model

        started = model.start_operation(label, true)
        committed = false
        result = yield
        committed = model.commit_operation if started
        result
      ensure
        if manage_operation && model && started && !committed
          begin
            model.abort_operation
          rescue StandardError
            nil
          end
        end
      end
    end
  end
end
