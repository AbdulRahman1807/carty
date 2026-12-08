# frozen_string_literal: true

# Saved settings laid over a document's defaults. Used by StorefrontConfig and BusinessSettings,
# which are both "defaults plus what the owner changed".
#
# A nil never replaces a default (so clearing a setting restores its default), hashes merge key by
# key, and anything else, lists included, replaces the default whole. This is not
# Hash#deep_merge, which would let a nil replace a default. The result shares nothing with the
# defaults or the saved values, so a caller can change it freely.
module ConfigOverlay
  # A copy of the defaults with the saved values laid over them. Saved values that are not a
  # Hash are ignored.
  def self.apply(defaults, saved)
    merge(defaults.deep_dup, saved.is_a?(Hash) ? saved : {})
  end

  def self.merge(target, source)
    target = target.dup
    source.each_pair do |key, val|
      target_val = target[key]
      if target_val.is_a?(Hash) && val.is_a?(Hash)
        target[key] = merge(target_val, val)
      elsif !val.nil?
        target[key] = val.deep_dup
      end
    end
    target
  end
  private_class_method :merge
end
