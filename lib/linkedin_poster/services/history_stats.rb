# frozen_string_literal: true

module LinkedinPoster
  module Services
    # Use case: "how am I doing this week?"
    #
    # Counts only — no AI. Over the last `days` days (by when the suggestion was made):
    #   - suggested / published, per kind (comment, post)
    #   - publish_rate: how many suggestions you actually used
    #   - avg_kept:     how much of the AI's text survived your edits (prompt quality)
    #   - angles:       which comment approaches you publish most
    #   - daily:        one row per day, for a simple chart
    class HistoryStats
      DAY = 24 * 60 * 60

      def initialize(history:, clock: -> { Time.now })
        @history = history
        @clock = clock
      end

      def call(days: 7)
        days = days.to_i.clamp(1, 90)
        today = @clock.call
        start = midnight(today) - ((days - 1) * DAY)
        entries = @history.since(start)
        published = entries.select(&:published?)

        {
          days:,
          since: start.iso8601,
          comments: counts(entries, "comment"),
          posts: counts(entries, "post"),
          publish_rate: ratio(published.size, entries.size),
          avg_kept: average(published.filter_map(&:kept_ratio)),
          angles: angles(entries),
          daily: daily(entries, start, days)
        }
      end

      private

      def counts(entries, kind)
        of_kind = entries.select { _1.kind == kind }
        { suggested: of_kind.size, published: of_kind.count(&:published?) }
      end

      def angles(entries)
        entries.select { _1.kind == "comment" && _1.angle.to_s.strip != "" }
               .group_by { _1.angle.strip.downcase }
               .map { |angle, list| { angle:, suggested: list.size, published: list.count(&:published?) } }
               .sort_by { [-_1[:published], -_1[:suggested], _1[:angle]] }
      end

      def daily(entries, start, days)
        Array.new(days) do |i|
          day = start + (i * DAY)
          on_day = entries.select { midnight(_1.created_at) == day }
          { date: day.strftime("%Y-%m-%d"), suggested: on_day.size, published: on_day.count(&:published?) }
        end
      end

      def midnight(time) = Time.new(time.year, time.month, time.day, 0, 0, 0, time.utc_offset)
      def ratio(part, total) = total.zero? ? nil : (part.to_f / total).round(2)
      def average(values) = values.empty? ? nil : (values.sum / values.size).round(2)
    end
  end
end
