# frozen_string_literal: true

module LinkedinPoster
  # The HISTORY PORT: where suggestions and publications are stored.
  #
  # Same idea as the LLM port (ADR-0001), now for storage: the core only knows this contract,
  # never ActiveRecord or SQLite. Any object with these methods is a history store:
  #
  #   create(**attrs)          # => Domain::HistoryEntry  (assigns id and created_at)
  #   find(id)                 # => Domain::HistoryEntry or nil
  #   update(id, **attrs)      # => Domain::HistoryEntry  (raises History::NotFound)
  #   since(time)              # => [Domain::HistoryEntry] created at or after `time`, oldest first
  #   recent(limit:, kind: nil)# => [Domain::HistoryEntry] newest first
  #
  # and only raises History::Error (and its subclasses).
  #
  # Adapters: History::Memory (here: tests and experiments) and ActiveRecordHistory
  # (app/repositories: the real SQLite file). Both pass the same contract test.
  module History
    class Error < LinkedinPoster::Error; end
    class NotFound < Error; end

    # In-memory store. Fast, no setup, forgets everything on restart.
    class Memory
      def initialize(clock: -> { Time.now })
        @clock = clock
        @entries = {}
        @next_id = 1
      end

      def create(**attrs)
        entry = Domain::HistoryEntry.new(**attrs, id: @next_id, created_at: @clock.call)
        @next_id += 1
        @entries[entry.id] = entry
      end

      def find(id) = @entries[Integer(id, exception: false)]

      def update(id, **attrs)
        entry = find(id) or raise NotFound, "no history entry with id #{id}"
        @entries[entry.id] = entry.with(**attrs)
      end

      def since(time) = @entries.values.select { _1.created_at >= time }.sort_by(&:created_at)

      def recent(limit:, kind: nil)
        @entries.values
                .select { kind.nil? || _1.kind == kind }
                .sort_by { [-_1.created_at.to_f, -_1.id] }
                .first(limit)
      end
    end
  end
end
