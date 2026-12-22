# frozen_string_literal: true

source "https://rubygems.org"

ruby ">= 3.2" # Data.define

# Only the HTTP layer uses gems. The core (lib/) is plain Ruby.
gem "rails", "~> 8.0"
gem "puma"
gem "dotenv" # loads .env automatically under Rails

# Phase 5: history (suggestions you got, posts you published). One file, no server to run.
gem "sqlite3", ">= 2.1"

group :test do
  gem "minitest", "~> 5.25" # Rails 8.0's test helpers expect Minitest 5
  gem "rake"
end
