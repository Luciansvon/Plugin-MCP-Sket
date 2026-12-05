# frozen_string_literal: true

require_relative 'mortise_tenon'
require_relative 'half_lap'
require_relative 'dado_rabbet'
require_relative 'bridle_joint'
require_relative 'dowel_domino'
require_relative 'finger_joint'
require_relative 'dovetail'
require_relative 'cam_lock'

module Bima
  module JoineryStudio
    module Joints
      module Catalog
        SOLVERS = { 'mortise_tenon' => MortiseTenon, 'half_lap' => HalfLap, 'dado_rabbet' => DadoRabbet,
                    'bridle_joint' => BridleJoint, 'dowel_domino' => DowelDomino, 'finger_joint' => FingerJoint,
                    'dovetail' => Dovetail, 'cam_lock' => CamLock }.freeze

        module_function

        def types
          SOLVERS.transform_values { |solver| solver::VARIANTS.dup }
        end

        def parameter_names(kind, variant)
          solver_for(kind, variant).parameter_names(variant.to_s)
        end

        def parameter_choices(kind, variant)
          solver_for(kind, variant).parameter_choices(variant.to_s)
        end

        def solve(host_box:, guest_box:, kind:, variant:, params:)
          kind = kind.to_s
          variant = variant.to_s
          solver = solver_for(kind, variant)
          unless host_box.is_a?(Math3D::OrientedBox) && guest_box.is_a?(Math3D::OrientedBox)
            raise ArgumentError, 'Host dan guest harus memiliki batas kotak yang valid.'
          end
          raise ArgumentError, 'Parameter sambungan harus berupa objek.' unless params.is_a?(Hash)

          result = solver.solve(host_box: host_box, guest_box: guest_box, variant: variant, params: params.transform_keys(&:to_s))
          result.merge(kind: kind, variant: variant)
        end

        def solver_for(kind, variant)
          solver = SOLVERS[kind.to_s]
          unless solver && solver::VARIANTS.include?(variant.to_s)
            raise ArgumentError, "Jenis atau varian sambungan belum didukung: #{kind}/#{variant}."
          end

          solver
        end
      end
    end
  end
end
