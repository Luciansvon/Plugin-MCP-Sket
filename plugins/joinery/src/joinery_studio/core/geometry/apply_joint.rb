# frozen_string_literal: true

require_relative 'prism'
require_relative 'solid_operator'
require_relative 'stored_cut_conflicts'
require_relative 'mortise_conflict_suggestions'
require_relative '../registry/storage_manager'
require_relative '../registry/sync_checker'
require_relative '../validation/instancing_guard'
require_relative '../../joints/catalog'

module Bima
  module JoineryStudio
    module ApplyJoint
      module_function

      def preview(pair:, kind:, variant:, params:, record: nil, model: nil)
        pair = pair.transform_keys(&:to_sym)
        boxes = preview_boxes(pair, record)
        solve = lambda do |selected_variant, selected_params|
          Joints::Catalog.solve(host_box: boxes.fetch(:host), guest_box: boxes.fetch(:guest), kind: kind,
                                variant: selected_variant, params: selected_params)
        end
        spec = solve.call(variant, params).merge(suggestions: [])
        return spec unless model

        conflicts = StoredCutConflicts.new(model: model, pair: pair, exclude: record&.fetch('joint_uuid'))
        ids = conflicts.joint_uuids(spec)
        return spec if ids.empty?

        warning = { severity: 'critical', code: 'mortise_collision', text: StoredCutConflicts::MESSAGE, joint_uuids: ids }
        suggestions = MortiseConflictSuggestions.build(spec: spec, requested_params: params, solve: solve, conflicts: conflicts)
        spec.merge(warnings: spec.fetch(:warnings) + [warning], suggestions: suggestions)
      end

      def preview_boxes(pair, record)
        return pair.transform_values(&:box) unless record

        pair.to_h do |role, occurrence|
          bounds = record.fetch('participants').fetch(role.to_s).fetch('stock_bounds_local')
          [role, Math3D::OrientedBox.from_bounds(*bounds, occurrence.transformation.to_a)]
        end
      end

      def call(model:, pair:, kind:, variant:, params:, instancing: 'reject', manage_operation: true)
        verify_model!(model)
        pair = refresh_pair!(pair)
        targets = case instancing
                  when 'reject'
                    require_unique!(pair)
                    [pair]
                  when 'make_unique'
                    [pair]
                  when 'symmetric'
                    symmetric_pairs(model, pair)
                  else
                    raise ArgumentError, 'Pilih cara menerapkan sambungan pada instance bersama.'
                  end
        specs = targets.map do |target|
          spec = preview(pair: target, kind: kind, variant: variant, params: params)
          verify_spec!(model, target, spec)
          spec
        end
        transaction(model, 'Buat sambungan', manage_operation) do
          results = targets.zip(specs).map do |target, spec|
            unless instancing == 'reject'
              # Another isolation may have cloned a shared ancestor of this pair.
              target = refresh_pair!(target, model: model)
              prevent_orphaning!(model, target)
              target = InstancingGuard.isolate(target)
            end
            require_unique!(target)
            stock = target.values.to_h { |occurrence| [occurrence.id, occurrence.stock_bounds] }
            commit_spec(model, target, spec, stock)
          end
          results.first
        end
      end

      def regenerate(model:, uuid:, kind: nil, variant: nil, params: nil, manage_operation: true)
        verify_model!(model)
        transaction(model, 'Edit sambungan', manage_operation) do
          record = StorageManager.read(model, uuid)
          rebuild(model, record, kind: kind, variant: variant, params: params)
        end
      end

      def sync_all(model:)
        verify_model!(model)
        records = StorageManager.list(model).select { |record| SyncChecker.status(model: model, record: record) == 'stale' }
        return 0 if records.empty?

        transaction(model, 'Sinkronkan semua sambungan', true) do
          records.each { |record| rebuild(model, record) }
          records.length
        end
      end

      def rebuild(model, record, kind: nil, variant: nil, params: nil)
        uuid = record.fetch('joint_uuid')
        pair = SyncChecker.pair(model, record)
        ensure_pair_editable!(pair)
        require_unique!(pair)
        spec = preview(
          pair: pair, kind: kind || record.fetch('joint_type'), variant: variant || record.fetch('subtype'),
          params: params || record.fetch('params'), record: record
        )
        verify_spec!(model, pair, spec, exclude: uuid)
        clear_tags(pair, uuid)
        record.fetch('operations').reverse_each do |operation|
          local = Prism.deserialize(operation)
          part = pair.fetch(local.fetch(:target))
          inverse = Prism.transform(local, part.transformation, reverse: true)
          Geometry::SolidOperator.apply!(occurrence: part, operations: [inverse])
        end
        stock = pair.to_h do |role, occurrence|
          [occurrence.id, record.fetch('participants').fetch(role.to_s).fetch('stock_bounds_local')]
        end
        commit_spec(model, pair, spec, stock, uuid: uuid)
      end

      def commit_spec(model, pair, spec, stock, uuid: SecureRandom.uuid)
        local = local_operations(pair, spec)
        spec.fetch(:operations).group_by { |operation| operation.fetch(:target) }.each do |role, operations|
          Geometry::SolidOperator.apply!(occurrence: pair.fetch(role), operations: operations)
        end
        record = JointRecord.build(pair: pair, spec: spec, stock: stock, operations: local, uuid: uuid)
        record['production_meta'] = pair.transform_keys(&:to_s).transform_values do |occurrence|
          fresh = Tools::Occurrence.from_path(occurrence.path.to_a)
          net = Math3D::OrientedBox.from_bounds(*stock.fetch(occurrence.id), occurrence.transformation.to_a)
          StorageManager.update_part(
            fresh.entity, uuid, record.fetch('joint_type'),
            net.half_sizes.max * 2 * MM_PER_INCH, fresh.box.half_sizes.max * 2 * MM_PER_INCH
          )
        end
        tag_geometry(pair, uuid, local)
        StorageManager.write(model, record)
        record
      end

      def local_operations(pair, spec)
        spec.fetch(:operations).map do |operation|
          Prism.transform(operation, pair.fetch(operation.fetch(:target)).transformation.inverse)
        end
      end

      def verify_spec!(model, pair, spec, exclude: nil)
        failure = spec.fetch(:warnings).find { |warning| (warning[:severity] || warning['severity']).to_s == 'critical' }
        raise ArgumentError, (failure[:text] || failure['text']) if failure
        raise ArgumentError, 'Tidak ada geometri sambungan yang bisa dibuat.' if spec.fetch(:operations).empty?

        conflicts = StoredCutConflicts.new(model: model, pair: pair, exclude: exclude)
        raise ArgumentError, StoredCutConflicts::MESSAGE unless conflicts.joint_uuids(spec).empty?
      end

      def refresh_pair!(pair, model: nil)
        result = pair.transform_values do |occurrence|
          path = model&.instance_path_from_pid_path(occurrence.id)
          fresh = Tools::Occurrence.from_path(path ? path.to_a : occurrence.path.to_a)
          if fresh.transformation.to_a != occurrence.transformation.to_a || fresh.stock_bounds != occurrence.stock_bounds
            raise ArgumentError, 'Part berubah setelah preview. Pilih ulang kedua part sebelum Apply.'
          end
          fresh
        end
        ensure_pair_editable!(result)
        result
      end

      def ensure_pair_editable!(pair)
        host, guest = pair.values_at(:host, :guest)
        if host.id == guest.id || host.id.start_with?(guest.id + '.') || guest.id.start_with?(host.id + '.')
          raise ArgumentError, 'Pilih dua part yang terpisah, tanpa hubungan induk dan anak.'
        end
        if pair.values.any? { |occurrence| occurrence.path.to_a.any?(&:locked?) }
          raise ArgumentError, 'Buka kunci grup atau komponen sebelum membuat sambungan.'
        end
      end

      def require_unique!(pair)
        return if InstancingGuard.check(pair: pair).values.all? { |count| count <= 1 }

        raise ArgumentError, 'Pilih Buat unik atau Semua simetris untuk part dengan definisi bersama.'
      end

      def prevent_orphaning!(model, pair)
        shared = pair.values.flat_map do |occurrence|
          path = occurrence.path.to_a
          path.each_index.filter_map do |index|
            next unless InstancingGuard.count(path[index].definition) > 1

            path.first(index + 1).map(&:persistent_id).join('.')
          end
        end
        return if shared.empty?

        StorageManager.list(model).each do |record|
          next unless record['participants']

          record.fetch('participants').each_value do |participant|
            id = JointRecord.path_id(participant)
            if shared.any? { |prefix| id == prefix || id.start_with?(prefix + '.') }
              raise ArgumentError, 'Make Unique akan memindahkan jalur sambungan yang sudah ada. Edit sambungan tersebut dahulu.'
            end
          end
        end
      end

      def symmetric_pairs(model, original)
        host_definition = original.fetch(:host).entity.definition
        guest_definition = original.fetch(:guest).entity.definition
        if host_definition == guest_definition
          raise ArgumentError, 'Dua peran memakai definisi yang sama. Gunakan Buat unik.'
        end
        groups = [host_definition, guest_definition].to_h { |definition| [definition, []] }
        find_occurrences(model.entities, [], groups)
        hosts, guests = groups.values_at(host_definition, guest_definition)
        snapshot = JointRecord.relative(original).to_a
        pairs = hosts.map do |host|
          matches = guests.filter_map do |guest|
            trial = { host: host, guest: guest }
            trial unless SyncChecker.changed?(snapshot, JointRecord.relative(trial).to_a)
          end
          raise ArgumentError, 'Setiap part simetris harus memiliki tepat satu pasangan dengan posisi relatif yang sama.' unless matches.size == 1

          matches.first
        end
        if pairs.empty? || pairs.map { |pair| pair[:guest].id }.uniq.size != guests.size || pairs.size != guests.size
          raise ArgumentError, 'Kumpulan part simetris tidak membentuk pasangan satu-satu.'
        end
        pairs.each { |pair| ensure_pair_editable!(pair) }
        pairs
      end

      def find_occurrences(entities, path, groups)
        entities.each do |entity|
          next unless Tools::Occurrence.instance?(entity)

          next_path = path + [entity]
          group = groups[entity.definition]
          group << Tools::Occurrence.from_path(next_path) if group
          find_occurrences(entity.definition.entities, next_path, groups)
        end
      end

      def clear_tags(pair, uuid)
        pair.each_value do |occurrence|
          occurrence.entity.definition.entities.each do |entity|
            next unless entity.get_attribute(StorageManager::GEOMETRY, 'jid') == uuid

            entity.delete_attribute(StorageManager::GEOMETRY, 'jid')
            entity.delete_attribute(StorageManager::GEOMETRY, 'role')
          end
        end
      end

      def tag_geometry(pair, uuid, local)
        local.group_by { |operation| operation.fetch(:target) }.each do |role, operations|
          pair.fetch(role).entity.definition.entities.each do |entity|
            next unless entity.is_a?(Sketchup::Face) || entity.is_a?(Sketchup::Edge)
            next if entity.get_attribute(StorageManager::GEOMETRY, 'jid')

            positions = entity.vertices.map { |vertex| vertex.position.to_a }
            operation = operations.find { |item| positions.all? { |point| Prism.contains?(item, point) } }
            next unless operation

            entity.set_attribute(StorageManager::GEOMETRY, 'jid', uuid)
            entity.set_attribute(StorageManager::GEOMETRY, 'role', "#{role}_#{operation.fetch(:action)}")
          end
        end
      end

      def verify_model!(model)
        return if model&.valid? && Sketchup.active_model == model

        raise ArgumentError, 'Model aktif berubah. Buka ulang panel untuk memilih part.'
      end

      def transaction(model, name, managed)
        return yield unless managed
        raise ArgumentError, 'SketchUp tidak dapat membuka operasi Undo.' unless model.start_operation(name, true)

        committed = false
        begin
          result = yield
          committed = model.commit_operation
          raise ArgumentError, 'SketchUp tidak dapat menyimpan sambungan.' unless committed

          result
        ensure
          model.abort_operation unless committed
        end
      end
    end
  end
end
