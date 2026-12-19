# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'MailjetWebhook', type: :request do
  let(:delivery_methods) do
    { 'email' => { 'options' => { webhook_username: 'mailjet', webhook_password: 'secret' } } }
  end
  let(:failures) { [] }

  def mailjet_event(name, message_id)
    JSON.parse(File.read("spec/sincerely/fixtures/mailjet_events/#{name}.json")).merge('MessageID' => message_id)
  end

  def notification(message_id, state = 'accepted')
    Notification.create!(recipient: 'jane@example.com', notification_type: 'email', message_id:, delivery_state: state)
  end

  def post_events(body, path: '/mailjet_webhook', credentials: %w[mailjet secret])
    authorization = ActionController::HttpAuthentication::Basic.encode_credentials(*credentials) if credentials
    post_raw(body.is_a?(String) ? body : body.to_json, path:, authorization:)
  end

  def post_raw(body, path: '/mailjet_webhook', authorization: nil)
    post path, params: body, headers: { 'CONTENT_TYPE' => 'application/json', 'Authorization' => authorization }.compact
  end

  def state_of(message_id)
    Notification.find_by(message_id:).delivery_state
  end

  around do |example|
    subscriber = ActiveSupport::Notifications.subscribe('delivery_failed.sincerely') do |*, payload|
      failures << payload[:state]
    end
    example.run
  ensure
    ActiveSupport::Notifications.unsubscribe(subscriber)
  end

  before do
    allow(Sincerely).to receive(:config).and_return(
      instance_double(Sincerely::SincerelyConfig, delivery_methods:, notification_model_name: 'Notification')
    )
  end

  describe 'events' do
    it 'processes a single event' do
      notification('1')
      post_events(mailjet_event('sent', 1))

      expect(response).to have_http_status(:ok)
      expect(state_of('1')).to eq('delivered')
    end

    context 'with a batch, including an event without a message id' do
      before do
        notification('2', 'delivered')
        notification('1')
        post_events(
          [mailjet_event('open', 2), mailjet_event('sent', nil), mailjet_event('sent', 1), mailjet_event('click', 2)]
        )
      end

      it 'processes it, keeping the order of each message events' do
        expect([state_of('1'), state_of('2')]).to eq(%w[delivered clicked])
        expect(Sincerely::EngagementEvent.order(:id).pluck(:event_type)).to eq(%w[open click])
      end
    end

    it 'ignores events Sincerely does not handle and messages it did not send' do
      notification('1', 'delivered')
      post_events([mailjet_event('unsub', 1), mailjet_event('sent', 999)])

      expect(response).to have_http_status(:ok)
      expect(state_of('1')).to eq('delivered')
    end

    it 'verifies the credentials once' do
      allow(ActionController::HttpAuthentication::Basic).to receive(:authenticate).and_call_original
      post_events([])

      expect(ActionController::HttpAuthentication::Basic).to have_received(:authenticate).once
    end
  end

  # Rails runs commit callbacks on one instance per row (the first saved, on 7.1+ defaults), so a
  # message's events must update the same instance for its failure to be instrumented.
  describe 'several events of one message' do
    before { notification('1') }

    it 'instruments delivery_failed when the message is delivered and then complained' do
      post_events([mailjet_event('sent', 1), mailjet_event('spam', 1)])

      expect([state_of('1'), failures]).to eq(['complained', ['complained']])
    end

    it 'does not instrument it when the complaint cannot be stored' do
      allow(Sincerely::EngagementEvent).to receive(:create!).and_raise(ActiveRecord::RecordInvalid)
      allow(Rails.error).to receive(:report)
      post_events([mailjet_event('sent', 1), mailjet_event('spam', 1)])

      expect([state_of('1'), failures]).to eq(['delivered', []])
    end

    it 'skips an event that cannot be stored and processes the next one' do
      allow(Sincerely::DeliveryEvent).to receive(:create!).and_raise(ActiveRecord::RecordInvalid)
      allow(Rails.error).to receive(:report)
      post_events([mailjet_event('sent', 1), mailjet_event('open', 1)])

      expect([response.status, state_of('1'), Sincerely::EngagementEvent.count]).to eq([200, 'opened', 1])
    end
  end

  describe 'a malformed body' do
    ['not json', '123', '[1, 2]', '"sent"'].each do |body|
      it "is a bad request: #{body}" do
        post_events(body)

        expect(response).to have_http_status(:bad_request)
      end
    end
  end

  describe 'authentication' do
    {
      'without credentials' => nil,
      'with a wrong password' => %w[mailjet wrong],
      'with a wrong username' => %w[other secret]
    }.each do |description, credentials|
      it "is unauthorized #{description}" do
        notification('1')
        post_events(mailjet_event('sent', 1), credentials:)

        expect(response).to have_http_status(:unauthorized)
        expect(state_of('1')).to eq('accepted')
      end
    end

    ['Basic', 'Basic dXNlcg=='].each do |header|
      it "is unauthorized with a malformed header: #{header}" do
        post_raw('[]', authorization: header)

        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'without configured credentials' do
      let(:delivery_methods) { { 'email' => { 'options' => {} } } }

      it 'is unauthorized, even with an empty username and password' do
        post_events([], credentials: ['', ''])

        expect(response).to have_http_status(:unauthorized)
      end
    end
  end

  describe 'failures' do
    before do
      notification('1')
      notification('2', 'delivered')
    end

    context 'when a failure event cannot be stored' do
      before do
        allow(Rails.error).to receive(:report)
        allow(Sincerely::EngagementEvent).to receive(:create!).and_raise(ActiveRecord::RecordInvalid)
        post_events([mailjet_event('sent', 1), mailjet_event('spam', 2)])
      end

      it 'skips it, with its state change and reason, and processes the rest' do
        expect([response.status, state_of('1'), state_of('2')]).to eq([200, 'delivered', 'delivered'])
        expect(Notification.find_by(message_id: '2').error_message).to be_nil
      end

      it 'does not instrument delivery_failed for it' do
        expect(failures).to be_empty
      end

      it 'reports it without the payload' do
        expect(Rails.error).to have_received(:report).with(
          an_instance_of(ActiveRecord::RecordInvalid),
          hash_including(source: 'mailjet_webhook.sincerely', context: { message_id: '2', event_type: 'complaint' })
        )
      end
    end

    # Sorted by message id, the open of message 1 is processed, then the failing record of message 2.
    it 'rolls the whole batch back on an unexpected error' do
      allow(Sincerely::DeliveryEvent).to receive(:create!).and_raise('database gone')
      post_events([mailjet_event('sent', 2), mailjet_event('open', 1)])

      expect([response.status, state_of('1'), state_of('2')]).to eq([500, 'accepted', 'delivered'])
      expect(Sincerely::EngagementEvent.count).to eq(0)
    end
  end

  describe 'host controllers' do
    it 'work without CSRF protection' do
      post_events([], path: '/api_mailjet_webhook')

      expect(response).to have_http_status(:ok)
    end

    context 'when the controller overrides create and the options' do
      it 'uses both overrides, the options calling super' do
        post_events([], path: '/overriding_mailjet_webhook', credentials: %w[mailjet custom-secret])

        expect(response.parsed_body).to eq('message' => 'custom')
      end

      it 'still checks the credentials before its own create' do
        post_events([], path: '/overriding_mailjet_webhook', credentials: %w[mailjet wrong])

        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'when another action delegates to create' do
      it 'processes an authenticated request' do
        notification('1')
        post_events(mailjet_event('sent', 1), path: '/delegating_mailjet_webhook')

        expect(state_of('1')).to eq('delivered')
      end

      it 'rejects a request with wrong credentials' do
        notification('1')
        post_events(mailjet_event('sent', 1), path: '/delegating_mailjet_webhook', credentials: %w[mailjet wrong])

        expect([response.status, state_of('1')]).to eq([401, 'accepted'])
      end
    end
  end
end
