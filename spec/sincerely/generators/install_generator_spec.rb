# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sincerely::Generators::InstallGenerator do
  include GeneratorSpec::TestCase

  tests(described_class)
  destination(File.join(Dir.tmpdir, 'files'))

  before do
    prepare_destination
  end

  context 'when executing the install generator' do
    context "when the file doesn't exist" do
      before do
        run_generator
      end

      it 'creates the initializer file with the right content' do
        assert_file('config/sincerely.yml') do |content|
          expect(content).to match(/model_name: Notification/)
        end
      end

      it 'keeps the ENV lookups for the app to evaluate, including the topic_arn the SES webhook requires' do
        assert_file('config/sincerely.yml') do |content|
          expect(content).to include("region: <%= ENV['AWS_REGION'] %>")
          expect(content).to include("configuration_set_name: <%= ENV['AWS_SES_CONFIGURATION_SET'] %>")
          expect(content).to include("topic_arn: <%= ENV['AWS_SNS_TOPIC_ARN'] %>")
        end
      end

      it 'documents the Mailjet configuration in comments, keeping its ENV lookups for the app' do
        assert_file('config/sincerely.yml') do |content|
          expect(content).to include('# delivery_system: Sincerely::DeliverySystems::EmailMailjet')
          expect(content).to include("#   api_key: <%= ENV['MAILJET_API_KEY'] %>")
          expect(content).to include("#   webhook_password: <%= ENV['MAILJET_WEBHOOK_PASSWORD'] %>")
        end
      end
    end
  end
end
