# frozen_string_literal: true

require_relative '../core/geometry/apply_joint'
require_relative '../core/geometry/axes_protector'
require_relative 'joint_diagram'

module Bima
  module JoineryStudio
    class JointSession
      DEFAULT_KIND = 'mortise_tenon' unless const_defined?(:DEFAULT_KIND, false)
      DEFAULT_VARIANT = 'blind' unless const_defined?(:DEFAULT_VARIANT, false)
      VIEWS = %i[xray exploded].freeze unless const_defined?(:VIEWS, false)
      INSTANCING = %w[reject make_unique symmetric].freeze unless const_defined?(:INSTANCING, false)

      attr_reader :spec, :record_id, :xray, :exploded
      attr_accessor :message

      def initialize
        @kind = DEFAULT_KIND
        @variant = DEFAULT_VARIANT
        @params = {}
        @xray = true
        @exploded = false
        @instancing = 'reject'
      end

      def choose(kind, variant, params: {})
        raise ArgumentError, 'Pilih jenis sambungan yang tersedia.' unless Joints::Catalog.types.fetch(kind, []).include?(variant)

        @kind, @variant, @params = kind, variant, params.dup
        @message = nil
      end

      def parameter(name, value)
        unless Joints::Catalog.parameter_names(@kind, @variant).include?(name)
          raise ArgumentError, 'Parameter tidak berlaku untuk varian ini.'
        end
        raise ArgumentError, 'Gunakan angka atau pilihan yang tersedia.' unless value.is_a?(Numeric) || value.is_a?(String)

        @params[name] = value
        @message = nil
      end

      def instancing(value)
        raise ArgumentError, 'Opsi instance tidak dikenal.' unless INSTANCING.include?(value)

        @instancing = value
        @message = nil
      end

      def toggle(view)
        raise ArgumentError, 'Mode preview tidak dikenal.' unless VIEWS.include?(view)

        name = "@#{view}"
        instance_variable_set(name, !instance_variable_get(name))
      end

      def reset_record
        @record_id = nil
        @record = nil
      end

      def edit(model, uuid)
        record = StorageManager.read(model, uuid)
        pair = SyncChecker.pair(model, record)
        choose(record.fetch('joint_type'), record.fetch('subtype'))
        @record = record
        @record_id = uuid
        @params = record.fetch('params').dup
        pair
      end

      def preview(pair, model: nil)
        @spec = nil
        @error = nil
        return unless pair

        @spec = ApplyJoint.preview(pair: pair, kind: @kind, variant: @variant, params: @params, record: @record, model: model)
      rescue ArgumentError => error
        @error = error.message
      end

      def use_suggestion(id)
        suggestion = suggestions.find { |item| item.fetch(:id) == id }
        raise ArgumentError, 'Pilihan koreksi sudah berubah. Periksa preview terbaru.' unless suggestion

        choose(suggestion.fetch(:kind), suggestion.fetch(:variant), params: suggestion.fetch(:params))
        @spec = nil
      end

      def apply(model, pair)
        raise ArgumentError, 'Pilih dua part dan periksa hasil preview.' unless pair && valid_spec?

        record = if @record_id
                   ApplyJoint.regenerate(model: model, uuid: @record_id, kind: @kind, variant: @variant, params: @params)
                 else
                   ApplyJoint.call(
                     model: model, pair: pair, kind: @kind, variant: @variant, params: @params, instancing: @instancing
                   )
                 end
        reset_record
        @message = "Sambungan tersimpan · #{record.fetch('joint_uuid')[0, 8]}"
        record
      end

      def preset
        { 'kind' => @kind, 'variant' => @variant, 'params' => @spec ? @spec.fetch(:params) : @params }
      end

      def load_preset(preset)
        choose(preset.fetch('kind'), preset.fetch('variant'))
        @params = preset.fetch('params').dup
      end

      def state(model, pair, presets: [])
        instancing = pair ? InstancingGuard.check(pair: pair) : { host_count: 0, guest_count: 0 }
        confirmed = instancing.values.all? { |count| count <= 1 } || @instancing != 'reject'
        records = records_for(model)
        {
          types: Joints::Catalog.types, kind: @kind, variant: @variant,
          parameter_names: Joints::Catalog.parameter_names(@kind, @variant),
          parameter_choices: Joints::Catalog.parameter_choices(@kind, @variant),
          params: @spec ? @spec.fetch(:params) : @params, warnings: warnings,
          diagram: JointDiagram.current(kind: @kind, variant: @variant, pair: pair, spec: @spec, record: @record),
          suggestions: pair ? suggestions.map { |item| item.slice(:id, :label) } : [],
          can_apply: !!(pair && confirmed && valid_spec?),
          xray: @xray, exploded: @exploded, record_id: @record_id, editing: !@record_id.nil?,
          display_unit: model ? unit(model) : 'mm',
          message: @message, records: records, presets: presets,
          instancing: instancing.merge(choice: @instancing), scale: scale_state(model, pair),
          can_export_dxf: records.any? { |record| record[:status] == 'synced' }
        }
      end

      def warnings
        return [{ severity: 'critical', code: 'geometry', text: @error }] if @error

        @spec ? @spec.fetch(:warnings) : []
      end

      def valid_spec?
        @spec && @spec.fetch(:operations).any? && warnings.none? do |warning|
          (warning[:severity] || warning['severity']).to_s == 'critical'
        end
      end

      private

      def suggestions
        @spec&.fetch(:suggestions, []) || []
      end

      def scale_state(model, pair)
        return { scaled: false, can_normalize: false } unless model && pair

        scale = Geometry::AxesProtector.preflight(model: model, pair: pair)
        @record_id ? scale.merge(can_normalize: false) : scale
      end

      def records_for(model)
        return [] unless model

        StorageManager.list(model).map do |record|
          label = record.fetch('participants', {}).values.map { |part| part['label'] }.join(' + ')
          { id: record.fetch('joint_uuid'), label: label.empty? ? 'Sambungan' : label,
            status: SyncChecker.status(model: model, record: record) }
        end
      end

      def unit(model)
        %w[in ft mm cm m yd][model.options['UnitsOptions']['LengthUnit'].to_i] || 'mm'
      end
    end
  end
end
