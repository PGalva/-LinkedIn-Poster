# frozen_string_literal: true

module LinkedinPoster
  module Services
    # Use case: "remember what the AI suggested", so you can later mark it as published
    # and see what works (Phase 5).
    #
    # Rule: history is a bonus. If storage fails, you still get your suggestion — this returns nil
    # instead of raising, and the UI simply hides the "I posted it" button.
    class RecordSuggestion
      EXCERPT_CHARS = 280

      def initialize(history:, logger: nil)
        @history = history
        @logger = logger
      end

      def comment(post:, suggestion:)
        save(
          kind: "comment",
          suggested_text: suggestion.text,
          angle: suggestion.angle,
          provider: suggestion.provider,
          post_url: post.url,
          post_author: post.author,
          post_author_headline: post.author_headline,
          post_excerpt: excerpt(post.text)
        )
      end

      def post(brief:, generated:)
        save(kind: "post", suggested_text: generated.to_text, provider: generated.provider, idea: brief.idea || brief.goal)
      end

      private

      def save(**attrs)
        @history.create(**attrs)
      rescue History::Error, ValidationError => e
        @logger&.warn("history not saved: #{e.message}")
        nil
      end

      def excerpt(text)
        text = text.to_s.strip
        text.length > EXCERPT_CHARS ? "#{text[0, EXCERPT_CHARS - 1].rstrip}…" : text
      end
    end
  end
end
