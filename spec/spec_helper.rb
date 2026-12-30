# frozen_string_literal: true

ENV['RAILS_ENV'] = 'test'

require 'sincerely'

require 'database_cleaner/active_record'
require 'generator_spec'
require 'action_controller'
require 'webmock/rspec'

require 'support/database_config'
require 'support/notification'
require 'support/custom_templates'
require 'support/sincerely/delivery_event'
require 'support/sincerely/engagement_event'
require 'support/shared_examples/processed_delivery_events'
require 'support/shared_examples/webhook_controller_generators'

include DatabaseConfig # rubocop:disable Style/MixinUsage

RSpec.configure do |config|
  config.expect_with :rspec do |c|
    c.syntax = :expect
  end

  ActiveRecord::Base.logger = Logger.new("#{File.dirname(__FILE__)}/test.log")

  init_database

  config.before(:suite) do
    DatabaseCleaner.strategy = :transaction
    DatabaseCleaner.clean_with(:truncation)
  end

  config.around(:each) do |example| # rubocop:disable RSpec/HookArgument
    DatabaseCleaner.cleaning do
      example.run
    end
  end
end
