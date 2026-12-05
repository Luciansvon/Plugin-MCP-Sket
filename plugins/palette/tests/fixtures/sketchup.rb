# frozen_string_literal: true

module Geom
  class Vector3d
    attr_accessor :x, :y, :z

    def initialize(x = 0.0, y = 0.0, z = 0.0)
      @x = x.to_f
      @y = y.to_f
      @z = z.to_f
    end

    def length
      Math.sqrt((@x * @x) + (@y * @y) + (@z * @z))
    end

    def normalize
      len = length
      return Vector3d.new(0.0, 0.0, 1.0) if len <= 1e-12

      Vector3d.new(@x / len, @y / len, @z / len)
    end

    def reverse
      Vector3d.new(-@x, -@y, -@z)
    end

    def dot(other)
      (@x * other.x) + (@y * other.y) + (@z * other.z)
    end

    def cross(other)
      Vector3d.new(
        (@y * other.z) - (@z * other.y),
        (@z * other.x) - (@x * other.z),
        (@x * other.y) - (@y * other.x)
      )
    end

    def +(other)
      Vector3d.new(@x + other.x, @y + other.y, @z + other.z)
    end

    def -(other)
      Vector3d.new(@x - other.x, @y - other.y, @z - other.z)
    end

    def transform(t)
      t.transform_vector(self)
    end
  end

  class Point3d
    attr_accessor :x, :y, :z

    def initialize(x = 0.0, y = 0.0, z = 0.0)
      @x = x.to_f
      @y = y.to_f
      @z = z.to_f
    end

    def +(vec)
      Point3d.new(@x + vec.x, @y + vec.y, @z + vec.z)
    end

    def -(other)
      Vector3d.new(@x - other.x, @y - other.y, @z - other.z)
    end

    def offset(vec, dist = 1.0)
      n = vec.normalize
      Point3d.new(@x + (n.x * dist), @y + (n.y * dist), @z + (n.z * dist))
    end

    def transform(t)
      t.transform_point(self)
    end

    def to_a
      [@x, @y, @z]
    end
  end

  class BoundingBox
    attr_reader :width, :height, :depth

    def initialize(width = 0.0, height = 0.0, depth = 0.0)
      @width = width.to_f
      @height = height.to_f
      @depth = depth.to_f
    end

    def empty?
      @width <= 0.0 && @height <= 0.0 && @depth <= 0.0
    end
  end

  class Transformation
    attr_reader :sx, :sy, :sz, :tx, :ty, :tz

    def self.scaling(sx, sy = sx, sz = sx)
      new(sx: sx, sy: sy, sz: sz)
    end

    def self.translation(vec)
      new(tx: vec.x, ty: vec.y, tz: vec.z)
    end

    def initialize(sx: 1.0, sy: 1.0, sz: 1.0, tx: 0.0, ty: 0.0, tz: 0.0)
      @sx = sx.to_f
      @sy = sy.to_f
      @sz = sz.to_f
      @tx = tx.to_f
      @ty = ty.to_f
      @tz = tz.to_f
    end

    def *(other)
      Transformation.new(
        sx: @sx * other.sx,
        sy: @sy * other.sy,
        sz: @sz * other.sz,
        tx: @tx + (@sx * other.tx),
        ty: @ty + (@sy * other.ty),
        tz: @tz + (@sz * other.tz)
      )
    end

    def inverse
      Transformation.new(
        sx: 1.0 / @sx,
        sy: 1.0 / @sy,
        sz: 1.0 / @sz,
        tx: -@tx / @sx,
        ty: -@ty / @sy,
        tz: -@tz / @sz
      )
    end

    def transform_point(pt)
      Point3d.new((pt.x * @sx) + @tx, (pt.y * @sy) + @ty, (pt.z * @sz) + @tz)
    end

    def transform_vector(vec)
      Vector3d.new(vec.x * @sx, vec.y * @sy, vec.z * @sz)
    end
  end
end

module Sketchup
  Vertex = Struct.new(:position)
  Layer = Struct.new(:name) do
    def display_name
      name
    end
  end

  class Texture
    attr_reader :filename, :width, :height

    def initialize(filename, width = 20.0, height = 10.0)
      @filename = filename
      @width = width.to_f
      @height = height.to_f
    end
  end

  class UVHelper
    def initialize(face)
      @face = face
    end

    def get_front_UVQ(pt)
      if @face.uv_mappings && !@face.uv_mappings.empty?
        pair = @face.uv_mappings.min_by do |p, _uv|
          dx = p.x - pt.x
          dy = p.y - pt.y
          dz = p.z - pt.z
          (dx * dx) + (dy * dy) + (dz * dz)
        end
        uv = pair[1]
        return Geom::Point3d.new(uv.x, uv.y, 1.0)
      end
      Geom::Point3d.new(pt.x / 20.0, pt.y / 10.0, 1.0)
    end
  end

  class Face
    attr_accessor :material, :back_material
    attr_reader :vertices, :normal, :uv_mappings, :positioned_calls

    def initialize(points, normal = Geom::Vector3d.new(0, 0, 1), area_sq_in: nil)
      @vertices = points.map { |pt| Vertex.new(pt) }
      @normal = normal
      @area_sq_in = area_sq_in
      @uv_mappings = []
      @positioned_calls = []
    end

    def area(transform = nil)
      base = if @area_sq_in
               @area_sq_in.to_f
             elsif @vertices.length >= 3
               e1 = @vertices[1].position - @vertices[0].position
               e2 = @vertices[-1].position - @vertices[0].position
               e1.cross(e2).length
             else
               0.0
             end
      return base unless transform

      sx = transform.sx.abs
      sy = transform.sy.abs
      sz = transform.sz.abs
      if @normal.z.abs > 0.5
        base * sx * sy
      elsif @normal.y.abs > 0.5
        base * sx * sz
      else
        base * sy * sz
      end
    end

    def position_material(material, pt_array, _on_front)
      @material = material
      @uv_mappings = pt_array.each_slice(2).to_a
      @positioned_calls << [material, @uv_mappings]
      true
    end

    def get_UVHelper(_front = true, _back = false, _tw = nil)
      UVHelper.new(self)
    end

    def valid?
      true
    end
  end

  class Definition
    attr_accessor :name, :bounds
    attr_reader :entities

    def initialize(name = 'Pintu', entities: [], bounds: nil)
      @name = name
      @entities = entities
      @bounds = bounds || Geom::BoundingBox.new(10.0, 20.0, 0.7)
    end
  end

  class Group
    attr_accessor :material, :locked, :layer, :transformation, :bounds
    attr_reader :name, :persistent_id, :entities

    def initialize(id, name = '', entities: [], bounds: nil, layer: nil, transformation: nil)
      @persistent_id = id
      @name = name
      @entities = entities
      @bounds = bounds || Geom::BoundingBox.new(20.0, 15.0, 1.0)
      @layer = layer
      @transformation = transformation || Geom::Transformation.new
    end

    def locked?
      !!@locked
    end

    def valid?
      true
    end
  end

  class ComponentInstance < Group
    attr_reader :definition

    def initialize(id, name = '', definition: nil, entities: [], bounds: nil, layer: nil, transformation: nil)
      super(id, name, entities: entities, bounds: bounds, layer: layer, transformation: transformation)
      @definition = definition || Definition.new('Pintu', entities: entities, bounds: bounds)
    end

    def entities
      @definition.entities
    end
  end

  class SelectionObserver; end
  class AppObserver; end
  Color = Struct.new(:red, :green, :blue)

  class << self
    attr_accessor :active_model, :registered_extensions, :version

    def observers
      @observers ||= []
    end

    def add_observer(observer)
      observers << observer
    end

    def remove_observer(observer)
      observers.delete(observer)
    end

    def register_extension(extension, enabled)
      registered_extensions << [extension, enabled]
    end

    def defaults_store
      @defaults_store ||= {}
    end

    def read_default(section, key, default = nil)
      defaults_store.fetch([section, key], default)
    end

    def write_default(section, key, value)
      defaults_store[[section, key]] = value
    end
  end
end

module UI
  class Command
    attr_accessor :tooltip, :small_icon, :large_icon
    attr_reader :label, :action

    def initialize(label, &action)
      @label = label
      @action = action
    end
  end

  class Toolbar
    attr_reader :items, :shown

    def initialize(_label)
      UI.toolbars << self
      @items = []
    end

    def add_item(command)
      @items << command
    end

    def get_last_state
      TB_NEVER_SHOWN
    end

    def show
      @shown = true
    end
  end

  class HtmlDialog
    STYLE_DIALOG = 0
    attr_reader :callbacks, :scripts, :properties, :file, :set_file_count

    def initialize(properties)
      UI.dialogs << self
      @properties = properties
      @scripts = []
      @callbacks = {}
      @set_file_count = 0
    end

    def set_file(file)
      @file = file
      @set_file_count += 1
    end

    def show; end
    def bring_to_front; end

    def add_action_callback(event, &handler)
      callbacks[event] = handler
    end

    def set_on_closed(&handler)
      @closed = handler
    end

    def close
      @closed.call
      @callbacks.clear
    end

    def execute_script(script)
      scripts << script
    end
  end

  class << self
    attr_accessor :next_openpanel_path, :next_savepanel_path

    def openpanel(_title, _dir = '', _filter = '')
      next_openpanel_path
    end

    def savepanel(_title, _dir = '', _filename = '')
      next_savepanel_path
    end

    def menu(name)
      menus[name] ||= Struct.new(:items) do
        def add_item(command)
          items << command
        end
      end.new([])
    end

    def menus
      @menus ||= {}
    end

    def toolbars
      @toolbars ||= []
    end

    def dialogs
      @dialogs ||= []
    end

    def timers
      @timers ||= {}
    end

    def start_timer(delay, repeat, &handler)
      @next_timer = (@next_timer || 0) + 1
      timers[@next_timer] = [delay, repeat, handler]
      @next_timer
    end

    def stop_timer(id)
      timers.delete(id)
    end

    def run_timers
      pending = timers.values
      timers.clear
      pending.each { |_, _, handler| handler.call }
    end
  end
end

TB_NEVER_SHOWN = -1
TB_VISIBLE = 1

def file_loaded?(path)
  ($palette_test_loaded ||= []).include?(path)
end

def file_loaded(path)
  ($palette_test_loaded ||= []) << path
end
