# frozen_string_literal: true

require_relative '../math/vector3'

module Bima
  module JoineryStudio
    module Prism
      module_function

      def transform(operation, transformation, reverse: false)
        action = operation.fetch(:action)
        action = action == :add ? :cut : :add if reverse
        profile = operation.fetch(:profile).map do |point|
          Geom::Point3d.new(*point).transform(transformation).to_a.map(&:to_f)
        end
        extrusion = Geom::Vector3d.new(*operation.fetch(:extrusion)).transform(transformation).to_a.map(&:to_f)
        { action: action, target: operation.fetch(:target), profile: profile, extrusion: extrusion }
      end

      def deserialize(operation)
        {
          action: operation.fetch('action').to_sym,
          target: operation.fetch('target').to_sym,
          profile: operation.fetch('profile'),
          extrusion: operation.fetch('extrusion')
        }
      end

      def overlap?(first, second)
        first_vertices, first_edges, first_normals = extent(first)
        second_vertices, second_edges, second_normals = extent(second)
        cross_axes = first_edges.product(second_edges).map { |a, b| Math3D::Vector3.cross(a, b) }
        (first_normals + second_normals + cross_axes).none? do |axis|
          math = Math3D::Vector3
          length = math.length(axis)
          next false if length <= 1e-10

          direction = math.scale(axis, 1.0 / length)
          left = first_vertices.map { |point| math.dot(point, direction) }.minmax
          right = second_vertices.map { |point| math.dot(point, direction) }.minmax
          [left.last, right.last].min - [left.first, right.first].max <= 1e-6
        end
      end

      def extent(operation)
        math = Math3D::Vector3
        points = operation.fetch(:profile)
        vector = operation.fetch(:extrusion)
        sides = points.each_index.map { |index| math.subtract(points[(index + 1) % points.size], points[index]) }
        vertices = points + points.map { |point| math.add(point, vector) }
        normals = sides.map { |side| math.cross(side, vector) }
        normals << math.cross(sides.first, sides[1])
        [vertices, sides + [vector], normals]
      end

      def contains?(operation, point)
        math = Math3D::Vector3
        profile = operation.fetch(:profile)
        vector = operation.fetch(:extrusion)
        first, second, third = profile
        normal = math.cross(math.subtract(second, first), math.subtract(third, second))
        thickness = math.dot(normal, vector)
        return false if thickness.abs <= 1e-12

        depth = math.dot(normal, math.subtract(point, first)) / thickness
        return false unless depth.between?(-1e-6, 1.0 + 1e-6)

        base = math.subtract(point, math.scale(vector, depth))
        profile.each_with_index.all? do |vertex, index|
          edge = math.subtract(profile[(index + 1) % profile.size], vertex)
          inward = math.dot(math.cross(edge, math.subtract(base, vertex)), normal)
          inward >= -1e-8
        end
      end
    end
  end
end
