# frozen_string_literal: true

module LinkedinPoster
  module Domain
    # A post the extension captured from the LinkedIn screen.
    # Validation lives HERE (in the domain), not in the controller: every entry
    # point (API, CLI, tests) gets the same rule for free.
    #
    # author_headline: the line under the author's name ("Design Manager at Acme"),
    #   used to tell recruiters and hiring managers from peers. Optional.
    # Engagement (Phase 4b), all optional — only what was visible on screen:
    #   reactions, comments: counts shown on the post
    #   age_hours:           how old the post is ("2d" -> 48)
    #   top_comments:        up to 3 comment texts, when you had the comments open
    CapturedPost = Data.define(:text, :author, :author_headline, :url,
                               :reactions, :comments, :age_hours, :top_comments) do
      def initialize(text:, author: nil, author_headline: nil, url: nil,
                     reactions: nil, comments: nil, age_hours: nil, top_comments: [])
        clean = text.to_s.strip
        raise ValidationError, "the post text is empty" if clean.empty?

        headline = author_headline.to_s.strip[0, 300]
        super(
          text: clean, author: author&.strip, author_headline: headline.empty? ? nil : headline, url:,
          reactions: count(reactions), comments: count(comments), age_hours: count(age_hours),
          top_comments: Array(top_comments).map { _1.to_s.strip[0, CapturedPost::MAX_COMMENT_CHARS] }
                                           .reject(&:empty?).uniq.first(CapturedPost::MAX_TOP_COMMENTS)
        )
      end

      # Did we see any engagement numbers at all?
      def engagement? = !(reactions.nil? && comments.nil? && age_hours.nil?)

      private

      # nil stays nil (not shown); anything else must be a non-negative integer.
      def count(value)
        return nil if value.nil? || value.to_s.strip.empty?

        number = Integer(value.to_s, exception: false)
        raise ValidationError, "engagement numbers must be non-negative integers" if number.nil? || number.negative?

        number
      end
    end

    # Constants go in a reopened class (inside the Data.define block they would land in Domain).
    class CapturedPost
      MAX_TOP_COMMENTS = 3
      MAX_COMMENT_CHARS = 300
    end
  end
end
