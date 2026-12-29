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

      def stub_sandbox_credentials
        allow(ENV).to receive(:[]).and_call_original
        allow(ENV).to receive(:[]).with('SMS_SANDBOX_API_KEY').and_return('fake')
        allow(ENV).to receive(:[]).with('SMS_SANDBOX_SENDER').and_return('+15550000000')
      end

      it 'isolates sandbox credentials in development and retains email' do
        stub_sandbox_credentials
        config = generated_config
        expect(config.dig('development', 'delivery_methods')).to include('sms', 'email')
        expected = { 'sandbox' => true, 'api_key' => 'fake', 'sender' => '+15550000000' }
        expect(config.dig('development', 'delivery_methods', 'sms', 'options')).to eq(expected)
      end

      it 'keeps sandbox credentials out of production' do
        stub_sandbox_credentials
        expect(generated_config.dig('production', 'delivery_methods')).not_to include('sms')
      end

      def generated_config
        source = File.read(File.join(destination_root, 'config/sincerely.yml'))
        YAML.safe_load(ERB.new(source).result, aliases: true)
      end

      it 'creates the initializer file with the right content' do
        assert_file('config/sincerely.yml') do |content|
          expect(content).to include('model_name: Notification')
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
          expect(content).to include("#   api_key: <%= ENV['MAILJET_API_KEY'].to_json %>")
          expect(content).to include("#   webhook_password: <%= ENV['MAILJET_WEBHOOK_PASSWORD'].to_json %>")
        end
      end
    end
  end
end
