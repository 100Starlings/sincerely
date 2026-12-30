# frozen_string_literal: true

ENV['RAILS_ENV'] = 'test'

require 'rails'
require 'action_controller/railtie'
require 'action_view/railtie'
require 'active_record/railtie'

ActiveRecord::Base.establish_connection(
  adapter: 'sqlite3',
  database: ':memory:'
)

require 'sincerely'

class TestApp < Rails::Application
  config.eager_load = false
  config.secret_key_base = 'test_secret_key_base_for_sincerely_specs'
  config.hosts << 'www.example.com'
  config.active_record.maintain_test_schema = false
  config.paths['config/database'] = [File.expand_path('config/database.yml', __dir__)]
  config.paths['config/routes.rb'] = []
  # As in apps on Rails 7.1+ defaults: commit callbacks run on the first instance saved per row.
  config.active_record.run_commit_callbacks_on_first_saved_instances_in_transaction = true
end

Rails.application.initialize!

# Off by default; the host ApplicationController below turns it back on, as host apps do.
ActionController::Base.allow_forgery_protection = false

require 'support/application_controller'
require 'support/aws_ses_webhook_controller'
require 'support/api_aws_ses_webhook_controller'
require 'support/overriding_aws_ses_webhook_controller'
require 'support/delegating_aws_ses_webhook_controller'
require 'support/mailjet_webhook_controller'
require 'support/api_mailjet_webhook_controller'
require 'support/overriding_mailjet_webhook_controller'
require 'support/delegating_mailjet_webhook_controller'

Rails.application.routes.draw do
  mount Sincerely::Engine => '/sincerely'
  post '/aws_ses_webhook', to: 'aws_ses_webhook#create'
  post '/api_aws_ses_webhook', to: 'api_aws_ses_webhook#create'
  post '/overriding_aws_ses_webhook', to: 'overriding_aws_ses_webhook#create'
  post '/delegating_aws_ses_webhook', to: 'delegating_aws_ses_webhook#receive'
  post '/mailjet_webhook', to: 'mailjet_webhook#create'
  post '/api_mailjet_webhook', to: 'api_mailjet_webhook#create'
  post '/overriding_mailjet_webhook', to: 'overriding_mailjet_webhook#create'
  post '/delegating_mailjet_webhook', to: 'delegating_mailjet_webhook#receive'
end

require 'rspec/rails'
require 'database_cleaner/active_record'

require 'support/database_config'
require 'support/notification'
require 'support/custom_templates'
require 'support/sincerely/delivery_event'
require 'support/sincerely/engagement_event'

include DatabaseConfig # rubocop:disable Style/MixinUsage

RSpec.configure do |config|
  config.expect_with :rspec do |c|
    c.syntax = :expect
  end

  config.include RSpec::Rails::RequestExampleGroup, type: :request
  config.include Sincerely::Engine.routes.url_helpers

  ActiveRecord::Base.logger = Logger.new("#{File.dirname(__FILE__)}/test.log")

  init_database

  config.before(:suite) do
    DatabaseCleaner.strategy = :transaction
    DatabaseCleaner.clean_with(:truncation)
  end

  config.around do |example|
    DatabaseCleaner.cleaning do
      example.run
    end
  end
end
