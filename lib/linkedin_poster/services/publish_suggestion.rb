# frozen_string_literal: true

module LinkedinPoster
  module Services
    # Use case: "I posted it". Stores what you actually published (after your edits),
    # when, and how much of the AI's text you kept.
    #
    # The tool never publishes on LinkedIn: you tell it you did. That is also the only way
    # to know which suggestions were good enough to use.
    class PublishSuggestion
      MAX_CHARS = 3_000

      def initialize(history:, kept_ratio: Text::KeptRatio.new, clock: -> { Time.now })
        @history = history
        @kept_ratio = kept_ratio
        @clock = clock
      end

      def call(id:, text:)
        text = text.to_s.strip
        raise ValidationError, "send the text you published" if text.empty?

        entry = @history.find(id) or raise History::NotFound, "no history entry with id #{id}"
        published = text[0, MAX_CHARS]

        @history.update(
          entry.id,
          status: "published",
          published_text: published,
          kept_ratio: @kept_ratio.call(entry.suggested_text, published),
          published_at: entry.published_at || @clock.call # marking twice keeps the first date
        )
      end
    end
  end
end
