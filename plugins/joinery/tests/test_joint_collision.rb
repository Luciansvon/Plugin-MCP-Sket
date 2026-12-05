# frozen_string_literal: true

require 'minitest/autorun'
require 'minitest/mock'
require_relative '../src/joinery_studio/core/geometry/apply_joint'
require_relative '../src/joinery_studio/ecosystem_bridge'

class JoineryJointCollisionTest < Minitest::Test
  Studio = Bima::JoineryStudio
  APPLY = Studio::ApplyJoint
  PRISM = Studio::Prism
  IDENTITY = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1].freeze
  PARAMS = { 'width_mm' => 10, 'height_mm' => 25, 'depth_mm' => 20, 'cheek_clearance_mm' => 0,
             'edge_clearance_mm' => 0, 'end_clearance_mm' => 0 }.freeze
  SAVED_UUID = '11111111-0000-0000-0000-000000000001'
  EDIT_UUID = '11111111-0000-0000-0000-000000000002'

  Part = Struct.new(:id, :box, :stock_bounds) do
    alias label id

    def transformation
      self
    end

    def inverse
      self
    end

    def to_a
      IDENTITY
    end
  end

  class Model
    attr_reader :reads

    def initialize(records)
      @rows = records.to_h { |record| [record.fetch('joint_uuid'), JSON.generate(record)] }
      @reads = 0
    end

    def attribute_dictionary(name)
      raise 'unexpected attribute dictionary' unless name == Studio::StorageManager::REGISTRY

      @reads += 1
      @rows
    end

    def start_operation(*_arguments)
      raise 'preview must never open a SketchUp operation'
    end
  end

  def test_preview_reports_other_record_and_checks_both_mitre_sides
    model = Model.new([previous_hole(target: :guest)])
    verify_local_coordinates do
      preview = current_preview(model)
      collision = preview.fetch(:warnings).find { |warning| warning.fetch(:code) == 'mortise_collision' }
      assert_equal 'critical', collision.fetch(:severity)
      assert_equal [SAVED_UUID], collision.fetch(:joint_uuids)
      assert_equal 1, model.reads

      suggestions = preview.fetch(:suggestions).to_h { |suggestion| [suggestion.fetch(:id), suggestion] }
      assert_equal %w[mitred shorten], suggestions.keys
      assert_equal 'front', suggestions.fetch('mitred').fetch(:params).fetch('mitre_side')
      assert_equal 'mitred', suggestions.fetch('mitred').fetch(:variant)
      assert_equal 13, suggestions.fetch('shorten').fetch(:params).fetch('depth_mm')
      assert_equal 'blind', suggestions.fetch('shorten').fetch(:variant)

      suggestions.each_value do |suggestion|
        checked = APPLY.preview(pair: pair, model: model, **suggestion.slice(:kind, :variant, :params))
        assert_empty checked.fetch(:warnings)
        assert_empty checked.fetch(:suggestions)
      end
      assert_raises(ArgumentError) { APPLY.verify_spec!(model, pair, preview) }
      without_preview_warnings = current_preview(nil)
      assert_raises(ArgumentError) { APPLY.verify_spec!(model, pair, without_preview_warnings) }
    end
  end

  def test_shortening_keeps_portable_dimensions_and_glue_clearance
    candidate = PARAMS.merge('depth_mm' => 20.8, 'end_clearance_mm' => 2.0, 'offset_mm' => 0.1, 'alignment' => 'custom')
    verify_local_coordinates do
      result = current_preview(Model.new([previous_hole]), params: candidate, variant: 'offset')
      shortened = result.fetch(:suggestions).find { |suggestion| suggestion.fetch(:id) == 'shorten' }
      assert_equal 'offset', shortened.fetch(:variant)
      assert_equal 11, shortened.fetch(:params).fetch('depth_mm')
      assert_equal candidate.slice('width_mm', 'height_mm', 'end_clearance_mm', 'offset_mm', 'alignment'),
                   shortened.fetch(:params).slice('width_mm', 'height_mm', 'end_clearance_mm', 'offset_mm', 'alignment')
    end
  end

  def test_edit_excludes_its_own_record_and_keeps_checking_other_paths
    current = current_preview(nil)
    edit_record = saved_record(EDIT_UUID, pair, current.fetch(:operations))
    elsewhere = previous_hole(host_id: '4.10')
    verify_local_coordinates do
      own_and_other_path = current_preview(Model.new([edit_record, elsewhere]), record: edit_record)
      assert_empty own_and_other_path.fetch(:warnings)
      assert_empty own_and_other_path.fetch(:suggestions)

      own_and_correct_path = current_preview(Model.new([edit_record, previous_hole]), record: edit_record)
      warning = own_and_correct_path.fetch(:warnings).find { |item| item.fetch(:code) == 'mortise_collision' }
      assert_equal [SAVED_UUID], warning.fetch(:joint_uuids)
    end
  end

  def test_full_depth_conflict_has_no_invalid_suggestions
    operation = {
      target: :host, action: :cut, extrusion: mm([0, -20, 0]),
      profile: [[44, 45, 195], [44, 45, 220], [45, 45, 220], [45, 45, 195]].map { |point| mm(point) }
    }
    model = Model.new([saved_record(SAVED_UUID, pair, [operation])])
    verify_local_coordinates do
      preview = current_preview(model)
      assert_equal ['mortise_collision'], preview.fetch(:warnings).map { |warning| warning.fetch(:code) }
      assert_empty preview.fetch(:suggestions)
    end
  end

  def test_mcp_preview_returns_model_aware_suggestions
    model = Model.new([previous_hole])
    bridge = Studio::EcosystemBridge
    verify_local_coordinates do
      bridge.stub(:selected_pair, pair) do
        result = bridge.preview_joint(model, { 'params' => PARAMS })
        assert result.fetch('ok')
        assert_equal 1, model.reads
        assert_equal ['mortise_collision'], result.fetch('warnings').map { |warning| warning.fetch(:code) }
        assert_equal %w[mitred shorten], result.fetch('suggestions').map { |suggestion| suggestion.fetch(:id) }
      end
    end
  end

  private

  def mm(point)
    point.map { |coordinate| coordinate / 25.4 }
  end

  def part(id, min, max)
    bounds = [mm(min), mm(max)]
    Part.new(id, Studio::Math3D::OrientedBox.from_bounds(*bounds, IDENTITY), bounds)
  end

  def pair
    { host: part('4.9', [0, 0, 0], [45, 45, 280]), guest: part('6', [45, 10, 180], [345, 35, 235]) }
  end

  def current_preview(model, params: PARAMS, variant: 'blind', record: nil)
    APPLY.preview(model: model, pair: pair, kind: 'mortise_tenon', variant: variant, params: params, record: record)
  end

  def previous_hole(target: :host, host_id: '4.9')
    host = part(host_id, [0, 0, 0], [45, 45, 280])
    rail = part('7', [22.7, 45, 180], [34.7, 345, 235])
    members = { host: host, guest: rail }
    preview = APPLY.preview(pair: members, kind: 'mortise_tenon', variant: 'blind', params: PARAMS.merge('width_mm' => 5.4))
    pocket = preview.fetch(:operations).first.merge(target: target)
    members = { host: rail, guest: host } if target == :guest
    saved_record(SAVED_UUID, members, [pocket])
  end

  def saved_record(uuid, members, operations)
    { 'joint_uuid' => uuid, 'schema_version' => 2, 'participants' => members.transform_keys(&:to_s).transform_values do |member|
        { 'path_persistent_ids' => member.id.split('.').map(&:to_i), 'stock_bounds_local' => member.stock_bounds }
      end,
      'params' => PARAMS, 'relative_transform_snapshot' => IDENTITY, 'operations' => operations }
  end

  def verify_local_coordinates(&block)
    PRISM.stub(:transform, ->(operation, _identity) { operation }, &block)
  end
end
