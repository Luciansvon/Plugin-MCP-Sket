# frozen_string_literal: true

require_relative '../core/boolean_kernel'

module Bima
  module CadOps
    MM_PER_INCH = 25.4 unless const_defined?(:MM_PER_INCH, false)
    SKETCHUP_TOLERANCE_IN = 0.001 unless const_defined?(:SKETCHUP_TOLERANCE_IN, false)
    AUTO_SCALE_FACTOR = 100.0 unless const_defined?(:AUTO_SCALE_FACTOR, false)
    ANGULAR_EPSILON = 1e-6 unless const_defined?(:ANGULAR_EPSILON, false)
    LINEAR_EPSILON = 1e-6 unless const_defined?(:LINEAR_EPSILON, false)

    META_DICT = 'EcoCAD_Meta' unless const_defined?(:META_DICT, false)
    BOM_DICT = 'bima_bom' unless const_defined?(:BOM_DICT, false)
    JOINERY_DICT = 'JoineryStudio_Meta' unless const_defined?(:JOINERY_DICT, false)
    NAMER_DICT = 'pulgin_namer' unless const_defined?(:NAMER_DICT, false)

    VALID_COMPONENT_MODES = %w[reject unique shared].freeze unless const_defined?(:VALID_COMPONENT_MODES, false)
    MAX_HISTORY_ENTRIES = 20 unless const_defined?(:MAX_HISTORY_ENTRIES, false)
    MAX_REPORT_IDS = 120 unless const_defined?(:MAX_REPORT_IDS, false)

    FURNITURE_PRESETS = [
      {
        id: 'fillet_r2',
        tab: 'bevel',
        label: 'Pingul Lengkung R2',
        summary: 'Tepi aman sentuh harian (2,0 mm)',
        operation: 'bevel',
        profile: 'fillet',
        distance_mm: 2.0,
        segments: 4,
        predicate: 'top_perimeter'
      },
      {
        id: 'fillet_r3',
        tab: 'bevel',
        label: 'Pingul Lengkung R3',
        summary: 'Daun meja & rak standar (3,0 mm)',
        operation: 'bevel',
        profile: 'fillet',
        distance_mm: 3.0,
        segments: 6,
        predicate: 'top_perimeter'
      },
      {
        id: 'fillet_r5',
        tab: 'bevel',
        label: 'Pingul Lengkung R5',
        summary: 'Sudut lembut furnitur anak (5,0 mm)',
        operation: 'bevel',
        profile: 'fillet',
        distance_mm: 5.0,
        segments: 8,
        predicate: 'vertical_outer'
      },
      {
        id: 'chamfer_1_5',
        tab: 'bevel',
        label: 'Pingul Miring 1,5 mm',
        summary: 'Chamfer rapi tepi kayu/HPL (1,5 mm)',
        operation: 'bevel',
        profile: 'chamfer',
        distance_mm: 1.5,
        segments: 1,
        predicate: 'hard_edges'
      },
      {
        id: 'chamfer_3',
        tab: 'bevel',
        label: 'Pingul Miring 3,0 mm',
        summary: 'Chamfer tegas rangka & kaki (3,0 mm)',
        operation: 'bevel',
        profile: 'chamfer',
        distance_mm: 3.0,
        segments: 1,
        predicate: 'top_perimeter'
      },
      {
        id: 'taper_5',
        tab: 'deform',
        label: 'Runcing Kaki 5°',
        summary: 'Kaki meja meruncing ringan',
        operation: 'taper',
        angle_deg: 5.0,
        axis: 'Z'
      },
      {
        id: 'taper_8',
        tab: 'deform',
        label: 'Runcing Kaki 8°',
        summary: 'Kaki meja bergaya skandinavia',
        operation: 'taper',
        angle_deg: 8.0,
        axis: 'Z'
      }
    ].freeze unless const_defined?(:FURNITURE_PRESETS, false)

    module_function

    def capabilities
      su_version = if defined?(Sketchup) && Sketchup.respond_to?(:version)
                     Sketchup.version.to_s
                   else
                     'offline-stub'
                   end
      entities_builder = defined?(Sketchup::Entities) &&
                         Sketchup::Entities.instance_methods.include?(:build)
      overlay = defined?(Sketchup::Overlay) ? true : false
      procedure = defined?(Sketchup::Procedure) ? true : false

      kernel_ready = defined?(Bima::CadOps::Core::BooleanKernel) && Core::BooleanKernel.available?

      {
        'plugin_version' => VERSION,
        'ruby_version' => RUBY_VERSION,
        'sketchup_version' => su_version,
        'entities_builder' => entities_builder,
        'overlay' => overlay,
        'procedure' => procedure,
        'auto_scale_factor' => AUTO_SCALE_FACTOR,
        'tier2_native_status' => kernel_ready ? 'rust_boolean_ready' : 'planned_phase_2'
      }
    end
  end
end
