# frozen_string_literal: true

require_relative "config/application"   # nova
require "rake/testtask"

Rails.application.load_tasks            # nova: traz db:prepare, db:migrate, etc.

Rake::TestTask.new(:test) do |t|
  t.libs << "lib" << "test"
  t.pattern = "test/**/*_test.rb"
  t.warning = false
end

task default: :test