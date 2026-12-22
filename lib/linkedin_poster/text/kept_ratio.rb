# frozen_string_literal: true

module LinkedinPoster
  module Text
    # "How much of the AI's suggestion survived your edits?"
    #
    # Counts the suggested words (with repeats) that are still in the published text and divides
    # by the number of suggested words. Order is ignored on purpose: moving a sentence is not
    # rewriting it. 1.0 = posted as suggested · 0.3 = mostly your own words.
    #
    # It measures prompt quality over time: if you keep rewriting comments, the prompt needs work.
    class KeptRatio
      def call(suggested, published)
        original = words(suggested)
        return 0.0 if original.empty?

        remaining = words(published).tally
        kept = original.count do |word|
          next false unless remaining[word].to_i.positive?

          remaining[word] -= 1
          true
        end
        (kept.to_f / original.size).round(2)
      end

      private

      def words(text) = text.to_s.downcase.scan(/[\p{L}\p{N}]+/)
    end
  end
end
