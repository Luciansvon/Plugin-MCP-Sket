# frozen_string_literal: true

require_relative '../core/math/oriented_box'

module Bima
  module JoineryStudio
    module Tools
      class Occurrence
        attr_reader :path, :label, :box, :id, :transformation, :stock_bounds

        def self.instance?(entity)
          entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance)
        end

        def self.from_path(path)
          instances = Array(path)
          unless !instances.empty? && instances.all? { |entity| instance?(entity) && entity.valid? }
            raise ArgumentError, 'Pilih grup atau komponen kayu yang masih ada di model.'
          end

          model = instances.first.model
          unless instances.first.parent == model &&
                 instances.each_cons(2).all? { |parent, child| child.parent == parent.definition }
            raise ArgumentError, 'Jalur komponen sudah berubah. Pilih ulang dari viewport.'
          end

          new(instances, model)
        rescue TypeError
          raise ArgumentError, 'Komponen sudah berubah atau dihapus. Pilih ulang dari viewport.'
        end

        def self.from_selection(model)
          selected = model.selection.to_a
          unless selected.length == 2 && selected.all? { |entity| instance?(entity) }
            raise ArgumentError, 'Dengan Select, pilih tepat dua grup atau komponen dalam konteks edit yang sama.'
          end

          prefix = Array(model.active_path)
          selected.map { |entity| from_path(prefix + [entity]) }
        end

        def initialize(instances, model)
          @instances = instances.dup.freeze
          @path = Sketchup::InstancePath.new(@instances)
          @id = @path.persistent_id_path.freeze
          @label = @instances.map { |entity| instance_label(entity) }.join(' › ').freeze
          bounds = @instances.last.definition.bounds
          raise ArgumentError, "#{@label} kosong. Pilih komponen yang berisi geometri." unless bounds.valid?

          @transformation = world_transformation(model)
          @stock_bounds = [bounds.min.to_a.map(&:to_f), bounds.max.to_a.map(&:to_f)]
          @box = build_box(@stock_bounds, @transformation)
        end

        def entity
          @instances.last
        end

        def valid?
          @instances.all?(&:valid?)
        end

        private

        def world_transformation(model)
          prefix = Array(model.active_path)
          if prefix.empty? || @instances.first(prefix.length) != prefix || @instances.length == prefix.length
            return @path.transformation
          end

          # Direct children of the open edit context already report world transforms.
          relative = @instances.drop(prefix.length)
          relative.drop(1).reduce(relative.first.transformation) do |transform, instance|
            transform * instance.transformation
          end
        end

        def build_box(bounds, transformation)
          Math3D::OrientedBox.from_bounds(*bounds, transformation.to_a)
        rescue ArgumentError
          raise ArgumentError, "#{@label} pipih, berskala nol, atau memiliki sumbu terdistorsi. Pilih komponen lain."
        end

        def instance_label(entity)
          name = clean_name(entity.name)
          name = clean_name(entity.definition.name) if name.empty?
          return name unless name.empty?

          entity.is_a?(Sketchup::Group) ? 'Grup' : 'Komponen'
        end

        def clean_name(value)
          value.to_s.encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
               .gsub(/[\p{Cc}\p{Cf}]/, ' ').strip
        end
      end
    end
  end
end
