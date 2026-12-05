# frozen_string_literal: true

module Bima
  module JoineryStudio
    DEFAULT_GAP_MM = 1.0 unless const_defined?(:DEFAULT_GAP_MM, false)
    MAX_GAP_MM = 1.0 unless const_defined?(:MAX_GAP_MM, false)
    MM_PER_INCH = 25.4 unless const_defined?(:MM_PER_INCH, false)

    def self.gap_mm(value)
      number = Float(value, exception: false)
      unless number && number.finite? && number.between?(0.0, MAX_GAP_MM)
        raise ArgumentError, 'Masukkan toleransi antara 0 dan 1 mm.'
      end

      number
    end
  end
end
