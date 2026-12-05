# frozen_string_literal: true

require 'json'
require_relative '../config/constants'
require_relative '../core/geometry/apply_joint'

module Bima
  module JoineryStudio
    module JointDiagram
      EXAMPLES_PATH = File.expand_path('../config/joint_examples.json', __dir__) unless const_defined?(:EXAMPLES_PATH, false)
      @examples = nil
      @reference_diagrams = {}

      module_function

      def current(kind:, variant:, pair:, spec:, record: nil)
        if pair && spec && !spec.fetch(:operations).empty?
          return diagram(ApplyJoint.preview_boxes(pair, record), spec.fetch(:operations), 'model')
        end

        @reference_diagrams[[kind, variant]] ||= example(kind, variant)
      end

      def example(kind, variant)
        @examples ||= JSON.parse(File.read(EXAMPLES_PATH, encoding: 'UTF-8')).to_h do |entry|
          [entry.values_at('kind', 'variant'), entry]
        end
        entry = @examples[[kind, variant]]
        return unless entry

        boxes = %i[host guest].to_h { |role| [role, example_box(entry, role)] }
        spec = Joints::Catalog.solve(host_box: boxes.fetch(:host), guest_box: boxes.fetch(:guest), kind: kind,
                                    variant: variant, params: entry.fetch('params'))
        diagram(boxes, spec.fetch(:operations), 'example')
      end

      def example_box(entry, role)
        angle = entry.fetch("#{role}_rotation_deg", 0) * Math::PI / 180
        sine = Math.sin(angle)
        cosine = Math.cos(angle)
        origin = inches(entry.fetch("#{role}_origin_mm", [0, 0, 0]))
        transform = [cosine, sine, 0, 0, -sine, cosine, 0, 0, 0, 0, 1, 0, *origin, 1]
        Math3D::OrientedBox.from_bounds(inches(entry.fetch("#{role}_min_mm")), inches(entry.fetch("#{role}_max_mm")), transform)
      end

      def inches(values)
        values.map { |value| value / MM_PER_INCH }
      end

      def diagram(boxes, operations, source)
        {
          source: source,
          parts: boxes.transform_values { |box| { center: box.center, axes: box.axes, half_sizes: box.half_sizes } },
          operations: operations.map { |operation| operation.slice(:target, :action, :profile, :extrusion) }
        }
      end
    end
  end
end
