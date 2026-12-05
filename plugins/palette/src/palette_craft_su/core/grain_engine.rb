# frozen_string_literal: true

require 'zlib'
require_relative 'selection_context'

module Luciansvon
  module PaletteCraftSU
    module GrainEngine
      module_function

      def auto_grain(model, targets, manage_operation: true)
        apply_uv_pass(model, targets, "#{NAME} · Auto-Grain", manage_operation: manage_operation) do |face, material, target, _idx, _shared|
          u_dir_m, v_dir_m, origin_m = face_basis_model_space(face, target.transform)
          position_with_basis(face, material, target.transform, origin_m, u_dir_m, v_dir_m, 0.0, 0.0)
        end
      end

      def flip_grain_90(model, targets, manage_operation: true)
        apply_uv_pass(model, targets, "#{NAME} · Putar Serat 90°", manage_operation: manage_operation) do |face, material, target, _idx, _shared|
          if face.respond_to?(:get_UVHelper) && face.material == material && face.vertices.length >= 3
            rotate_existing_uv_90(face, material)
          else
            u_dir_m, v_dir_m, origin_m = face_basis_model_space(face, target.transform)
            position_with_basis(face, material, target.transform, origin_m, v_dir_m, u_dir_m.reverse, 0.0, 0.0)
          end
        end
      end

      def uv_jitter(model, targets, seed: nil, manage_operation: true)
        base_seed = seed.nil? ? 'palette_craft_jitter' : seed.to_s
        apply_uv_pass(model, targets, "#{NAME} · UV Jitter", manage_operation: manage_operation) do |face, material, target, face_idx, _shared|
          hash = Zlib.crc32("#{base_seed}:#{target.id}:#{face_idx}")
          du = ((hash & 0xFFFF) / 65_535.0 * 0.85).round(4)
          dv = (((hash >> 16) & 0xFFFF) / 65_535.0 * 0.85).round(4)

          if face.respond_to?(:get_UVHelper) && face.material == material && face.vertices.length >= 3
            shift_existing_uv(face, material, du, dv)
          else
            u_dir_m, v_dir_m, origin_m = face_basis_model_space(face, target.transform)
            position_with_basis(face, material, target.transform, origin_m, u_dir_m, v_dir_m, du, dv)
          end
        end
      end

      def continuous_grain(model, targets, manage_operation: true)
        shared = { origin_m: nil }
        apply_uv_pass(model, targets, "#{NAME} · Continuous Grain", manage_operation: manage_operation) do |face, material, target, _idx, ctx|
          u_dir_m, v_dir_m, origin_m = face_basis_model_space(face, target.transform)
          ctx[:origin_m] ||= origin_m
          ref = ctx[:origin_m]
          tex_w, tex_h = texture_dimensions(material)
          delta = origin_m - ref
          base_u = delta.dot(u_dir_m) / tex_w
          base_v = delta.dot(v_dir_m) / tex_h
          position_with_basis(face, material, target.transform, origin_m, u_dir_m, v_dir_m, base_u, base_v)
        end
      end

      def apply_uv_pass(model, targets, operation_name, manage_operation: true)
        raise ArgumentError, 'Model tidak tersedia.' unless model

        resolved = normalize_targets(model, targets)
        return { 'ok' => true, 'faces_updated' => 0, 'targets_updated' => 0 } if resolved.empty?

        faces_updated = 0
        targets_updated = 0
        shared = { origin_m: nil }

        run_in_operation(model, operation_name, manage_operation) do
          resolved.each do |target|
            next if target.locked

            faces = collect_faces(target.instance)
            next if faces.empty?

            target_changed = false
            faces.each_with_index do |face, face_idx|
              material = textured_material_for_face(face, target.instance)
              next unless material

              did_update = yield(face, material, target, face_idx, shared)
              if did_update
                faces_updated += 1
                target_changed = true
              end
            end
            targets_updated += 1 if target_changed
          end
        end

        {
          'ok' => true,
          'faces_updated' => faces_updated,
          'targets_updated' => targets_updated
        }
      end

      def run_in_operation(model, operation_name, manage_operation)
        if manage_operation
          unless model.start_operation(operation_name, true)
            raise 'SketchUp gagal memulai transaksi serat.'
          end
        end

        begin
          result = yield
          if manage_operation && !model.commit_operation
            raise 'SketchUp gagal menyimpan transaksi serat.'
          end
          result
        rescue StandardError
          model.abort_operation if manage_operation
          raise
        end
      end

      def normalize_targets(model, targets)
        return SelectionContext.paintable_targets(model) if targets.nil?

        list = targets.is_a?(Array) ? targets : [targets]
        list.filter_map do |item|
          if item.is_a?(SelectionContext::Target)
            item
          elsif SelectionContext.container?(item)
            SelectionContext.build_target(item, SelectionContext.instance_transform(item), item.locked?)
          end
        end
      end

      def collect_faces(instance)
        SelectionContext.container_entities(instance).select do |entity|
          defined?(Sketchup::Face) && entity.is_a?(Sketchup::Face) && (!entity.respond_to?(:valid?) || entity.valid?)
        end
      end

      def textured_material_for_face(face, container_instance)
        return face.material if face.material&.texture
        return container_instance.material if face.material.nil? && container_instance.material&.texture

        nil
      end

      def texture_dimensions(material)
        tex = material.texture
        w = tex.respond_to?(:width) ? tex.width.to_f : 10.0
        h = tex.respond_to?(:height) ? tex.height.to_f : 10.0
        [w > 0.0 ? w : 10.0, h > 0.0 ? h : 10.0]
      end

      def face_basis_model_space(face, world_transform)
        t = world_transform || (defined?(Geom::Transformation) ? Geom::Transformation.new : nil)
        pts = face.vertices.map { |v| transform_point(v.position, t) }
        origin_m = pts.first

        longest_vec = nil
        longest_len = 0.0
        pts.each_with_index do |pt, idx|
          nxt = pts[(idx + 1) % pts.length]
          vec = nxt - pt
          len = vec.length
          if len > longest_len
            longest_len = len
            longest_vec = vec
          end
        end

        normal_m = compute_model_normal(face, pts, t)
        u_dir_m = if longest_vec && longest_len > 1e-6
                    projected = project_onto_plane(longest_vec, normal_m)
                    projected.length > 1e-6 ? projected.normalize : fallback_u_axis(normal_m)
                  else
                    fallback_u_axis(normal_m)
                  end
        v_dir_m = normal_m.cross(u_dir_m).normalize
        [u_dir_m, v_dir_m, origin_m]
      end

      def compute_model_normal(face, pts_model, transform)
        if pts_model.length >= 3
          e1 = pts_model[1] - pts_model[0]
          e2 = pts_model[2] - pts_model[0]
          cross = e1.cross(e2)
          return cross.normalize if cross.length > 1e-6
        end
        n = face.normal
        transform ? n.transform(transform).normalize : n.normalize
      end

      def project_onto_plane(vec, normal)
        vec - scale_vector(normal, vec.dot(normal))
      end

      def fallback_u_axis(normal)
        ref = normal.z.abs < 0.9 ? Geom::Vector3d.new(0, 0, 1) : Geom::Vector3d.new(1, 0, 0)
        normal.cross(ref).normalize
      end

      def position_with_basis(face, material, world_transform, origin_m, u_dir_m, v_dir_m, offset_u, offset_v)
        tex_w, tex_h = texture_dimensions(material)
        inv_t = world_transform ? world_transform.inverse : nil

        pm0 = origin_m
        pm1 = origin_m + scale_vector(u_dir_m, tex_w)
        pm2 = origin_m + scale_vector(v_dir_m, tex_h)

        pl0 = transform_point(pm0, inv_t)
        pl1 = transform_point(pm1, inv_t)
        pl2 = transform_point(pm2, inv_t)

        uv0 = Geom::Point3d.new(offset_u, offset_v, 0.0)
        uv1 = Geom::Point3d.new(offset_u + 1.0, offset_v, 0.0)
        uv2 = Geom::Point3d.new(offset_u, offset_v + 1.0, 0.0)

        face.position_material(material, [pl0, uv0, pl1, uv1, pl2, uv2], true)
        true
      end

      def rotate_existing_uv_90(face, material)
        sample = sample_three_vertices(face)
        return false unless sample

        uvh = face.get_UVHelper(true, false)
        mapping = []
        sample.each do |pt|
          uvq = uvh.get_front_UVQ(pt)
          q = uvq.z.abs > 1e-6 ? uvq.z : 1.0
          u = uvq.x / q
          v = uvq.y / q
          mapping << pt
          mapping << Geom::Point3d.new(-v, u, 0.0)
        end
        face.position_material(material, mapping, true)
        true
      end

      def shift_existing_uv(face, material, du, dv)
        sample = sample_three_vertices(face)
        return false unless sample

        uvh = face.get_UVHelper(true, false)
        mapping = []
        sample.each do |pt|
          uvq = uvh.get_front_UVQ(pt)
          q = uvq.z.abs > 1e-6 ? uvq.z : 1.0
          u = (uvq.x / q) + du
          v = (uvq.y / q) + dv
          mapping << pt
          mapping << Geom::Point3d.new(u, v, 0.0)
        end
        face.position_material(material, mapping, true)
        true
      end

      def sample_three_vertices(face)
        pts = face.vertices.map(&:position)
        return nil if pts.length < 3

        p0 = pts[0]
        p1 = pts[1]
        e1 = p1 - p0
        p2 = pts[2..].find do |pt|
          e1.cross(pt - p0).length > 1e-5
        end
        return nil unless p2

        [p0, p1, p2]
      end

      def transform_point(point, transform)
        transform ? point.transform(transform) : point
      end

      def scale_vector(vec, scalar)
        Geom::Vector3d.new(vec.x * scalar, vec.y * scalar, vec.z * scalar)
      end
    end
  end
end
