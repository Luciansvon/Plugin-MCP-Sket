# frozen_string_literal: true

require_relative '../../tools/occurrence'

module Bima
  module JoineryStudio
    module InstancingGuard
      module_function

      def check(pair:)
        shared = pair.transform_values do |occurrence|
          occurrence.path.to_a.map { |instance| count(instance.definition) }.max
        end
        { host_count: shared.fetch(:host), guest_count: shared.fetch(:guest) }
      end

      def isolate(pair)
        paths = pair.transform_values { |occurrence| occurrence.path.to_a }
        paths.each_value do |path|
          path.each_index do |depth|
            instance = path.fetch(depth)
            next unless count(instance.definition) > 1

            isolate_at(instance, depth, paths)
          end
        end
        paths.transform_values { |path| Tools::Occurrence.from_path(path) }
      end

      def isolate_at(instance, depth, paths)
        old_definition = instance.definition
        old_entities = old_definition.entities.to_a
        affected = paths.values.select { |path| path[depth] == instance && path[depth + 1] }
        instance.make_unique
        raise ArgumentError, 'Definisi part tidak dapat dibuat unik.' if instance.definition == old_definition

        new_entities = instance.definition.entities.to_a
        affected.each do |path|
          old_child = path.fetch(depth + 1)
          ordinal = old_entities.index(old_child)
          child = ordinal && new_entities[ordinal]
          unless Tools::Occurrence.instance?(child) && child.definition == old_child.definition &&
                 child.transformation.to_a == old_child.transformation.to_a
            raise ArgumentError, 'Jalur part bersarang tidak dapat dipetakan sesudah Make Unique.'
          end
          path[depth + 1] = child
        end
      end

      def count(definition)
        return definition.count_used_instances if definition.respond_to?(:count_used_instances)

        definition.instances.length
      end
    end
  end
end
