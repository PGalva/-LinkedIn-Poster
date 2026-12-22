# frozen_string_literal: true

module LinkedinPoster
  module Domain
    # One thing the tool suggested (a comment or a post) and what you did with it.
    #
    # Lifecycle: "suggested" (the AI wrote it) -> "published" (you said "I posted it").
    #
    # - suggested_text: what the AI wrote
    # - published_text: what you actually posted, after your edits
    # - kept_ratio:     share of the AI's words still in what you posted (0.0–1.0).
    #                   High = the suggestion was good as it was; low = you rewrote it.
    # - post_*:         the feed post you commented on (comments only)
    # - idea:           what you typed in the Post Creator (posts only)
    HistoryEntry = Data.define(
      :id, :kind, :status, :suggested_text, :angle, :provider,
      :post_url, :post_author, :post_author_headline, :post_excerpt, :idea,
      :published_text, :kept_ratio, :created_at, :published_at
    ) do
      def initialize(id:, kind:, suggested_text:, created_at:, status: "suggested", angle: nil, provider: nil,
                     post_url: nil, post_author: nil, post_author_headline: nil, post_excerpt: nil, idea: nil,
                     published_text: nil, kept_ratio: nil, published_at: nil)
        kinds = self.class::KINDS
        statuses = self.class::STATUSES
        raise ValidationError, "kind must be one of #{kinds.join(', ')} (got #{kind.inspect})" unless kinds.include?(kind)
        raise ValidationError, "status must be one of #{statuses.join(', ')} (got #{status.inspect})" unless statuses.include?(status)

        super
      end

      def published? = status == "published"

      def to_h
        super.transform_values { _1.is_a?(Time) ? _1.iso8601 : _1 }
      end
    end

    # Outside the block on purpose: constants written inside Data.define's block would land
    # in Domain, not in HistoryEntry.
    HistoryEntry::KINDS = %w[comment post].freeze
    HistoryEntry::STATUSES = %w[suggested published].freeze
  end
end
