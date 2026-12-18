# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'AwsSesWebhook', type: :request do
  let(:delivery_methods) do
    {
      'email' => {
        'delivery_system' => 'Sincerely::DeliverySystems::EmailAwsSes',
        'options' => { region: 'region', access_key_id: 'key', secret_access_key: 'secret', topic_arn: }
      }
    }
  end
  let(:verifier) { instance_double(Aws::SNS::MessageVerifier, authenticate!: true) }
  let(:message) { notification_message }

  def topic_arn = 'arn:aws:sns:region:123456789012:sincerely-events'

  def notification_message(topic: topic_arn)
    { 'Type' => 'Notification', 'TopicArn' => topic,
      'Message' => { 'eventType' => 'Delivery', 'mail' => { 'messageId' => 'msg-1' } }.to_json }
  end

  def post_message(path = '/aws_ses_webhook')
    post path, params: message.to_json, headers: { 'CONTENT_TYPE' => 'text/plain' }
  end

  before do
    allow(Aws::SNS::MessageVerifier).to receive(:new).and_return(verifier)
    allow(Sincerely).to receive(:config).and_return(instance_double(Sincerely::SincerelyConfig, delivery_methods:))
    allow(Sincerely::Services::ProcessDeliveryEvent).to receive(:call)
  end

  describe 'a notification' do
    it 'processes the SES event in the message' do
      post_message

      expect(response).to have_http_status(:ok)
      expect(Sincerely::Services::ProcessDeliveryEvent)
        .to have_received(:call).with(event: an_instance_of(Sincerely::Services::Events::AwsSesDeliveryEvent))
    end

    it 'verifies the signature once' do
      post_message

      expect(verifier).to have_received(:authenticate!).once
    end

    it 'builds the event from the payload it parsed once' do
      post_message

      expect(Sincerely::Services::ProcessDeliveryEvent).to have_received(:call) do |event:|
        expect(event.event).to be(controller.send(:event_payload))
      end
    end
  end

  describe 'logging' do
    let(:log) { StringIO.new }

    around do |example|
      original = AwsSesWebhookController.logger
      example.run
    ensure
      AwsSesWebhookController.logger = original
    end

    it 'logs the payload at debug level' do
      AwsSesWebhookController.logger = Logger.new(log, level: :debug)
      post_message

      expect(log.string).to include('msg-1')
    end

    it 'keeps the payload out of the info level' do
      AwsSesWebhookController.logger = Logger.new(log, level: :info)
      post_message

      expect(log.string).not_to include('msg-1')
    end
  end

  describe 'a subscription confirmation' do
    let(:sns_client) { instance_double(Aws::SNS::Client, confirm_subscription: true) }
    let(:message) { { 'Type' => 'SubscriptionConfirmation', 'TopicArn' => topic_arn, 'Token' => 'token' } }

    before { allow(Aws::SNS::Client).to receive(:new).and_return(sns_client) }

    it 'confirms the subscription' do
      post_message

      expect(response).to have_http_status(:ok)
      expect(sns_client).to have_received(:confirm_subscription).with(topic_arn:, token: 'token')
    end

    context 'when it comes from another topic' do
      let(:message) { super().merge('TopicArn' => 'arn:aws:sns:region:210987654321:attacker-topic') }

      it 'is forbidden and not confirmed' do
        post_message

        expect(response).to have_http_status(:forbidden)
        expect(sns_client).not_to have_received(:confirm_subscription)
      end
    end
  end

  describe 'rejected requests' do
    it 'does not process a message with an invalid signature' do
      allow(verifier).to receive(:authenticate!).and_raise(Aws::SNS::MessageVerifier::VerificationError)

      post_message

      expect(Sincerely::Services::ProcessDeliveryEvent).not_to have_received(:call)
    end

    context 'when the message comes from another topic' do
      let(:message) { notification_message(topic: 'arn:aws:sns:region:210987654321:attacker-topic') }

      it 'is forbidden and not processed' do
        post_message

        expect(response).to have_http_status(:forbidden)
        expect(Sincerely::Services::ProcessDeliveryEvent).not_to have_received(:call)
      end
    end

    {
      'no topic_arn is configured' => { 'email' => { 'options' => { region: 'region' } } },
      'no delivery method is configured' => nil,
      'the email delivery method has no options' => { 'email' => { 'delivery_system' => 'EmailAwsSes' } }
    }.each do |description, methods|
      context "when #{description}" do
        let(:delivery_methods) { methods }

        it 'is forbidden and not processed' do
          post_message

          expect(response).to have_http_status(:forbidden)
          expect(Sincerely::Services::ProcessDeliveryEvent).not_to have_received(:call)
        end
      end
    end
  end

  describe 'host controllers' do
    it 'work without CSRF protection' do
      post_message('/api_aws_ses_webhook')

      expect(response).to have_http_status(:ok)
    end

    context 'when the controller overrides create and the options' do
      let(:message) { notification_message(topic: 'arn:aws:sns:region:123456789012:custom-topic') }

      it 'uses both overrides, the options calling super' do
        post_message('/overriding_aws_ses_webhook')

        expect(response.parsed_body).to eq('message' => 'custom')
      end

      it 'rejects an invalid signature before its own create' do
        allow(verifier).to receive(:authenticate!).and_raise(Aws::SNS::MessageVerifier::VerificationError)

        post_message('/overriding_aws_ses_webhook')

        expect(response).not_to have_http_status(:ok)
        expect(response.body).not_to include('{"message":"custom"}')
      end
    end

    context 'when another action delegates to create' do
      it 'processes a genuine message' do
        post_message('/delegating_aws_ses_webhook')

        expect(response).to have_http_status(:ok)
        expect(Sincerely::Services::ProcessDeliveryEvent).to have_received(:call)
      end

      it 'does not process a message with an invalid signature' do
        allow(verifier).to receive(:authenticate!).and_raise(Aws::SNS::MessageVerifier::VerificationError)

        post_message('/delegating_aws_ses_webhook')

        expect(Sincerely::Services::ProcessDeliveryEvent).not_to have_received(:call)
      end

      context 'with a message from another topic' do
        let(:message) { notification_message(topic: 'arn:aws:sns:region:210987654321:attacker-topic') }

        it 'is forbidden and not processed' do
          post_message('/delegating_aws_ses_webhook')

          expect(response).to have_http_status(:forbidden)
          expect(Sincerely::Services::ProcessDeliveryEvent).not_to have_received(:call)
        end
      end
    end

    context 'when the overriding controller gets a message from another topic' do
      it 'still checks the topic before its own create' do
        post_message('/overriding_aws_ses_webhook')

        expect(response).to have_http_status(:forbidden)
      end
    end
  end
end
