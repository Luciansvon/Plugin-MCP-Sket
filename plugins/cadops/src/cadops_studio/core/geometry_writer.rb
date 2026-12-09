# frozen_string_literal: true

module Bima
  module CadOps
    module GeometryWriter
      module_function

      # Writes faces using Sketchup::EntitiesBuilder (SU 2022+) with automatic fallback to add_face.
      def write_faces(entities, face_specs, with_indices: false)
        raise ArgumentError, 'Koleksi entities tidak valid.' unless entities
        return [] if face_specs.nil? || face_specs.empty?

        if entities.respond_to?(:build)
          write_with_builder(entities, face_specs, with_indices: with_indices)
        else
          write_with_fallback(entities, face_specs, with_indices: with_indices)
        end
      end

      def write_with_builder(entities, face_specs, with_indices: false)
        created = []
        entities.build do |builder|
          face_specs.each_with_index do |spec, spec_idx|
            outer = spec.fetch(:outer)
            holes = spec[:holes]
            face = if holes && !holes.empty?
                     builder.add_face(outer, holes: holes)
                   else
                     builder.add_face(outer)
                   end
            next unless face

            apply_face_properties(face, spec)
            created << (with_indices ? [spec_idx, face] : face)
          end
        end
        created
      end

      def write_with_fallback(entities, face_specs, with_indices: false)
        created = []
        face_specs.each_with_index do |spec, spec_idx|
          outer = spec.fetch(:outer)
          face = entities.add_face(outer)
          next unless face

          holes = spec[:holes]
          if holes && !holes.empty?
            holes.each do |hole_pts|
              hole_face = entities.add_face(hole_pts)
              hole_face.erase! if hole_face && hole_face.respond_to?(:valid?) && hole_face.valid?
            end
          end

          apply_face_properties(face, spec)
          created << (with_indices ? [spec_idx, face] : face)
        end
        created
      end

      def apply_face_properties(face, spec)
        face.material = spec[:material] if spec.key?(:material) && spec[:material]
        face.back_material = spec[:back_material] if spec.key?(:back_material) && spec[:back_material]
        return unless spec[:soft_edges] && face.respond_to?(:edges)

        face.edges.each do |edge|
          edge.soft = true if edge.respond_to?(:soft=)
          edge.smooth = true if edge.respond_to?(:smooth=)
        end
      end
    end
  end
end
