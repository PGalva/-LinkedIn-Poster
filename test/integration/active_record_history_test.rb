# frozen_string_literal: true

# The SQLite store must behave exactly like History::Memory: same contract test.
ENV["RAILS_ENV"] = "test"
ENV["LLM_PROVIDER"] = "fake"
ENV["PROFILE_PATH"] = File.expand_path("../../config/profile.example.yml", __dir__)

require_relative "../../config/environment"
require "rails/test_help"
require_relative "../history/history_contract"

class ActiveRecordHistoryTest < ActiveSupport::TestCase
  include HistoryContract

  def store = @store ||= ActiveRecordHistory.new

  # Rows created in the same second still come back in creation order (id breaks the tie).
  test "entries are returned as domain objects, not ActiveRecord rows" do
    entry = new_comment

    assert_kind_of LinkedinPoster::Domain::HistoryEntry, entry
    assert_kind_of LinkedinPoster::Domain::HistoryEntry, store.recent(limit: 1).first
  end
end
