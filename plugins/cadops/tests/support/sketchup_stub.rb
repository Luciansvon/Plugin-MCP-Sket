# frozen_string_literal: true

unless defined?(SketchupStubLoaded)
  SketchupStubLoaded = true
  $LOADED_FEATURES << 'sketchup.rb' unless $LOADED_FEATURES.include?('sketchup.rb')
  $LOADED_FEATURES << 'extensions.rb' unless $LOADED_FEATURES.include?('extensions.rb')

  module Geom
    class Point3d
      attr_reader :x, :y, :z

      def initialize(x = 0.0, y = 0.0, z = 0.0)
        @x = x.to_f
        @y = y.to_f
        @z = z.to_f
      end

      def to_a
        [@x, @y, @z]
      end

      def +(other)
        Point3d.new(@x + other.x, @y + other.y, @z + other.z)
      end

      def -(other)
        Vector3d.new(@x - other.x, @y - other.y, @z - other.z)
      end

      def distance(other)
        dx = @x - other.x
        dy = @y - other.y
        dz = @z - other.z
        Math.sqrt((dx * dx) + (dy * dy) + (dz * dz))
      end

      def self.linear_combination(w1, p1, w2, p2)
        Point3d.new(
          (w1 * p1.x) + (w2 * p2.x),
          (w1 * p1.y) + (w2 * p2.y),
          (w1 * p1.z) + (w2 * p2.z)
        )
      end

      def transform(tr)
        m = tr.to_a
        Point3d.new(
          (m[0] * @x) + (m[4] * @y) + (m[8] * @z) + m[12],
          (m[1] * @x) + (m[5] * @y) + (m[9] * @z) + m[13],
          (m[2] * @x) + (m[6] * @y) + (m[10] * @z) + m[14]
        )
      end
    end

    class Vector3d
      attr_reader :x, :y, :z

      def initialize(x = 0.0, y = 0.0, z = 0.0)
        @x = x.to_f
        @y = y.to_f
        @z = z.to_f
      end

      def to_a
        [@x, @y, @z]
      end

      def length
        Math.sqrt((@x**2) + (@y**2) + (@z**2))
      end

      def normalize
        l = length
        return Vector3d.new(0, 0, 1) if l <= 1e-9

        Vector3d.new(@x / l, @y / l, @z / l)
      end

      def dot(other)
        (@x * other.x) + (@y * other.y) + (@z * other.z)
      end

      def *(other)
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
    end

    class Transformation
      attr_reader :matrix

      def self.new(arg = nil)
        super(arg)
      end

      def self.scaling(origin_or_factor, factor = nil)
        f = (factor || origin_or_factor).to_f
        new([f, 0, 0, 0, 0, f, 0, 0, 0, 0, f, 0, 0, 0, 0, 1])
      end

      def self.translation(vec)
        arr = vec.respond_to?(:to_a) ? vec.to_a : vec
        new([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, arr[0].to_f, arr[1].to_f, arr[2].to_f, 1])
      end

      def initialize(arg = nil)
        @matrix = arg.is_a?(Array) && arg.length == 16 ? arg.map(&:to_f) : [1.0, 0, 0, 0, 0, 1.0, 0, 0, 0, 0, 1.0, 0, 0, 0, 0, 1.0]
      end

      def to_a
        @matrix.dup
      end

      def *(other)
        a = @matrix
        b = other.to_a
        out = Array.new(16, 0.0)
        4.times do |col|
          4.times do |row|
            sum = 0.0
            4.times { |k| sum += a[(k * 4) + row] * b[(col * 4) + k] }
            out[(col * 4) + row] = sum
          end
        end
        Transformation.new(out)
      end
    end

    class BoundingBox
      attr_reader :min, :max

      def initialize
        @min = Point3d.new(0, 0, 0)
        @max = Point3d.new(0, 0, 0)
        @valid = false
      end

      def add(*pts)
        flat = pts.length == 1 && pts.first.is_a?(Array) && !pts.first.empty? && !pts.first.first.is_a?(Numeric) ? pts.first : pts
        list = flat.all? { |x| x.is_a?(Numeric) } ? [flat] : flat
        list.each do |pt|
          p = pt.is_a?(Point3d) ? pt : Point3d.new(*pt)
          if !@valid
            @min = p
            @max = p
            @valid = true
          else
            @min = Point3d.new([@min.x, p.x].min, [@min.y, p.y].min, [@min.z, p.z].min)
            @max = Point3d.new([@max.x, p.x].max, [@max.y, p.y].max, [@max.z, p.z].max)
          end
        end
        self
      end

      def valid?
        @valid
      end

      def width
        @valid ? (@max.x - @min.x).abs : 0.0
      end

      def height
        @valid ? (@max.y - @min.y).abs : 0.0
      end

      def depth
        @valid ? (@max.z - @min.z).abs : 0.0
      end

      def center
        Point3d.new((@min.x + @max.x) * 0.5, (@min.y + @max.y) * 0.5, (@min.z + @max.z) * 0.5)
      end
    end
  end

  module Sketchup
    @loaded_files = {}
    @extensions = []
    @active_model = nil

    class << self
      attr_reader :active_model, :extensions

      def active_model=(model)
        @active_model = model
        (@app_observers || []).dup.each { |observer| observer.onActivateModel(model) }
      end

      def add_observer(observer)
        (@app_observers ||= []) << observer
      end

      def remove_observer(observer)
        @app_observers.delete(observer)
      end

      def version
        '27.0.0'
      end

      def register_extension(extension, enabled)
        (@extensions ||= []) << [extension, enabled]
      end

      def file_loaded?(path)
        !!(@loaded_files ||= {})[path]
      end

      def file_loaded(path)
        (@loaded_files ||= {})[path] = true
      end
    end

    class SelectionObserver; end
    class ModelObserver; end
    class AppObserver; end
    Color = Struct.new(:red, :green, :blue)

    class Overlay
      attr_reader :overlay_id
      attr_accessor :enabled

      def initialize(id, _name, description: '')
        @overlay_id = id
        @valid = true
      end

      def valid?
        @valid
      end

      def invalidate
        @valid = false
      end
    end

    class Overlays < Array
      def add(overlay)
        return false if any? { |item| item.overlay_id == overlay.overlay_id }

        self << overlay
        true
      end

      def remove(overlay)
        delete(overlay)&.invalidate
      end
    end

    class View
      attr_accessor :vpwidth, :vpheight, :drawing_color, :line_width, :line_stipple
      attr_reader :drawings, :labels

      def initialize
        @vpwidth = 920
        @vpheight = 610
        @drawings = []
        @labels = []
      end

      def invalidate; end

      def draw2d(mode, points)
        @drawings << [mode, points]
      end

      def draw_text(_point, label, _options)
        @labels << label
      end
    end

    class Material
      attr_reader :name, :display_name

      def initialize(name)
        @name = name
        @display_name = name
      end
    end

    class Entity
      @@next_id = 100

      attr_reader :entityID, :persistent_id, :attributes

      def initialize
        @@next_id += 1
        @entityID = @@next_id
        @persistent_id = @@next_id
        @valid = true
        @attributes = {}
      end

      def valid?
        @valid
      end

      def erase!
        @valid = false
      end

      def get_attribute(dict, key, default = nil)
        @attributes.dig(dict, key).nil? ? default : @attributes.dig(dict, key)
      end

      def set_attribute(dict, key, value)
        (@attributes[dict] ||= {})[key] = value
      end

      def attribute_dictionary(dict)
        @attributes[dict]
      end
    end

    class Vertex < Entity
      attr_accessor :position

      def initialize(point)
        super()
        @position = point
      end
    end

    class Edge < Entity
      attr_accessor :start, :end, :faces, :soft, :smooth

      def initialize(v1, v2)
        super()
        @start = v1
        @end = v2
        @faces = []
        @soft = false
        @smooth = false
      end

      def vertices
        [@start, @end]
      end

      def length
        (@end.position - @start.position).length
      end

      def other_vertex(v)
        v == @start ? @end : @start
      end

      def soft?
        !!@soft
      end

      def smooth?
        !!@smooth
      end

      def reversed_in?(face)
        idx1 = face.vertices.index(@start)
        idx2 = face.vertices.index(@end)
        return false unless idx1 && idx2

        ((idx1 + 1) % face.vertices.length) != idx2
      end
    end

    class Face < Entity
      attr_accessor :vertices, :edges, :normal, :material, :back_material, :area

      def initialize(vertices:, edges:, normal:, area: 10.0)
        super()
        @vertices = vertices
        @edges = edges
        @normal = normal
        @area = area
        @material = nil
        @back_material = nil
      end
    end

    class Entities
      include Enumerable

      attr_reader :items, :built_with_builder

      def initialize
        @items = []
        @built_with_builder = false
      end

      def each(&block)
        @items.select(&:valid?).each(&block)
      end

      def to_a
        @items.select(&:valid?)
      end

      def length
        to_a.length
      end

      def add_raw(entity)
        @items << entity
        entity
      end

      def add_group
        defn = ComponentDefinition.new('Group')
        grp = Group.new(defn)
        @items << grp
        grp
      end

      def add_instance(defn, tr)
        inst = ComponentInstance.new(defn, tr)
        inst.parent_entities = self
        @items << inst
        inst
      end

      def add_face(*points, holes: nil)
        pts_raw = points.length == 1 && points.first.is_a?(Array) && points.first.first.is_a?(Array) || (points.length == 1 && points.first.first.is_a?(Geom::Point3d)) ? points.first : points
        pts = pts_raw.map { |p| p.is_a?(Geom::Point3d) ? p : Geom::Point3d.new(*p) }
        verts = pts.map { |p| Vertex.new(p) }
        edges = verts.each_with_index.map { |v, i| Edge.new(v, verts[(i + 1) % verts.length]) }
        v1 = pts[1] - pts[0]
        v2 = pts[2] - pts[0]
        nx = (v1.y * v2.z) - (v1.z * v2.y)
        ny = (v1.z * v2.x) - (v1.x * v2.z)
        nz = (v1.x * v2.y) - (v1.y * v2.x)
        face = Face.new(vertices: verts, edges: edges, normal: Geom::Vector3d.new(nx, ny, nz).normalize)
        edges.each { |e| e.faces << face; @items << e }
        @items << face
        face
      end

      def build
        @built_with_builder = true
        builder = EntitiesBuilder.new(self)
        yield(builder)
      end

      def erase_entities(list)
        Array(list).each(&:erase!)
      end

      def transform_entities(tr, ents)
        @transform_history ||= []
        @transform_history << [tr, Array(ents).length]
      end

      attr_reader :transform_history
    end

    class EntitiesBuilder
      def initialize(entities)
        @entities = entities
      end

      def add_face(outer, holes: nil)
        @entities.add_face(outer, holes: holes)
      end
    end

    class ComponentDefinition < Entity
      attr_accessor :name, :entities, :instances, :manifold_flag

      def initialize(name = 'Def')
        super()
        @name = name
        @entities = Entities.new
        @instances = []
        @manifold_flag = true
      end

      def manifold?
        @manifold_flag
      end

      def invalidate_bounds; end

      def bounds
        box = Geom::BoundingBox.new
        @entities.to_a.each do |ent|
          if ent.is_a?(Face)
            ent.vertices.each { |v| box.add(v.position) }
          elsif ent.is_a?(Edge)
            box.add(ent.start.position, ent.end.position)
          elsif ent.respond_to?(:definition)
            b = ent.definition.bounds
            box.add(b.min.transform(ent.transformation), b.max.transform(ent.transformation)) if b.valid?
          end
        end
        box
      end
    end

    class ContainerEntity < Entity
      attr_accessor :name, :definition, :transformation, :locked, :material, :parent_entities

      def initialize(definition, tr = Geom::Transformation.new, name = '')
        super()
        @definition = definition
        @transformation = tr
        @name = name
        @locked = false
        @material = nil
        @parent_entities = nil
        definition.instances << self
      end

      def locked?
        @locked
      end

      def explode
        added = []
        if @parent_entities
          @definition.entities.to_a.each do |ent|
            @parent_entities.add_raw(ent)
            added << ent
          end
        end
        erase!
        added
      end

      def make_unique
        copy = ComponentDefinition.new("#{@definition.name}#1")
        cloned = {}
        @definition.entities.to_a.each do |ent|
          dup_ent = ent.dup
          dup_ent.instance_variable_set(:@attributes, ent.attributes.dup)
          if dup_ent.is_a?(Edge)
            dup_ent.faces = ent.faces.dup
          elsif dup_ent.is_a?(Face)
            dup_ent.edges = ent.edges.dup
          end
          cloned[ent] = dup_ent
          copy.entities.add_raw(dup_ent)
        end
        copy.entities.to_a.each do |ent|
          if ent.is_a?(Edge)
            ent.faces = ent.faces.map { |f| cloned[f] || f }
          elsif ent.is_a?(Face)
            ent.edges = ent.edges.map { |e| cloned[e] || e }
          end
        end
        copy.manifold_flag = @definition.manifold_flag
        @definition.instances.delete(self)
        @definition = copy
        copy.instances << self
        self
      end
    end

    class Group < ContainerEntity
      def entities
        @definition.entities
      end
    end
    class ComponentInstance < ContainerEntity; end

    class InstancePath
      def initialize(path)
        @path = path
      end

      def transformation
        @path.reduce(Geom::Transformation.new) { |acc, n| acc * n.transformation }
      end
    end

    class Selection
      include Enumerable

      def initialize
        @items = []
      end

      def each(&block)
        @items.each(&block)
      end

      def set(items)
        @items = Array(items)
      end

      def add_observer(_obs); end
      def remove_observer(_obs); end
    end

    class Model
      attr_reader :entities, :selection, :operations, :overlays, :active_view
      attr_accessor :active_path

      def initialize
        @entities = Entities.new
        @selection = Selection.new
        @active_path = []
        @operations = []
        @overlays = Overlays.new
        @active_view = View.new
        @valid = true
        @observers = []
      end

      def valid?
        @valid
      end

      def start_operation(name, _disable_ui = true)
        @operations << [:start, name]
        true
      end

      def commit_operation
        @operations << [:commit]
        true
      end

      def abort_operation
        @operations << [:abort]
        true
      end

      def add_observer(obs)
        @observers << obs
      end

      def remove_observer(obs)
        @observers.delete(obs)
      end
    end
  end

  class SketchupExtension
    attr_accessor :creator, :description, :version
    attr_reader :name, :entry

    def initialize(name, entry)
      @name = name
      @entry = entry
    end
  end

  module UI
    class << self
      def menu(_name)
        @menu ||= Toolbar.new('Extensions')
      end

      def start_timer(_sec, _repeat, &block)
        block.call
      end

      def scale_factor(_view)
        1.25
      end
    end

    class Command
      attr_accessor :tooltip, :status_bar_text, :small_icon, :large_icon

      def initialize(_name, &block)
        @block = block
      end

      def trigger
        @block&.call
      end
    end

    class Toolbar
      attr_reader :items

      def initialize(_name)
        @items = []
      end

      def add_item(cmd)
        @items << cmd
      end

      def add_separator; end

      def get_last_state
        TB_NEVER_SHOWN
      end

      def show; end
      def restore; end
    end

    class HtmlDialog
      STYLE_DIALOG = 0
      STYLE_UTILITY = 1
      attr_reader :callbacks, :scripts, :file_loaded_path, :size, :options

      class << self
        attr_accessor :last
      end

      def initialize(**options)
        @callbacks = {}
        @scripts = []
        @visible = false
        @options = options
        set_size(options[:width], options[:height])
        self.class.last = self
      end

      def set_size(w, h)
        @size = [
          w.clamp(@options.fetch(:min_width, 0), @options.fetch(:max_width, Float::INFINITY)),
          h.clamp(@options.fetch(:min_height, 0), @options.fetch(:max_height, Float::INFINITY))
        ]
      end

      alias get_content_size size
      alias set_content_size set_size

      def add_action_callback(name, &block)
        @callbacks[name] = block
      end

      def set_on_closed(&block)
        @on_closed = block
      end

      def set_file(path)
        @file_loaded_path = path
      end

      def show
        @visible = true
      end

      def visible?
        @visible
      end

      def bring_to_front; end

      def execute_script(js)
        @scripts << js
      end

      def simulate_close
        @visible = false
        @on_closed&.call
      end

      alias close simulate_close
    end
  end
end

TB_NEVER_SHOWN = 0 unless defined?(TB_NEVER_SHOWN)
TB_VISIBLE = 1 unless defined?(TB_VISIBLE)
GL_LINES = 1 unless defined?(GL_LINES)
GL_LINE_LOOP = 2 unless defined?(GL_LINE_LOOP)
GL_LINE_STRIP = 3 unless defined?(GL_LINE_STRIP)
GL_QUADS = 7 unless defined?(GL_QUADS)
TextAlignCenter = 1 unless defined?(TextAlignCenter)
TextAlignRight = 2 unless defined?(TextAlignRight)
TextVerticalAlignBoundsTop = 0 unless defined?(TextVerticalAlignBoundsTop)

def file_loaded?(path)
  Sketchup.file_loaded?(path)
end

def file_loaded(path)
  Sketchup.file_loaded(path)
end
