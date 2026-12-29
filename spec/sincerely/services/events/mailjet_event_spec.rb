# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sincerely::Services::Events::MailjetEvent do
  subject(:mailjet_event) { described_class.new(event) }

  let(:event) { JSON.parse(File.read("spec/sincerely/fixtures/mailjet_events/#{fixture}.json")) }

  context 'with the sent event' do
    let(:fixture) { 'sent' }

    it 'is a delivery, keeping the SMTP reply' do
      expect(mailjet_event).to have_attributes(
        event_type: 'delivery', notification_type: 'email', message_id: '19421777835146490',
        recipient: 'api@mailjet.com', timestamp: Time.at(1_433_333_949).utc, delivery_system: :mailjet,
        options: { 'smtp_reply' => 'sent (250 2.0.0 OK 1433333948 fa5si855896wjc.199 - gsmtp)' }, failure_reason: nil
      )
    end
  end

  context 'with the open event' do
    let(:fixture) { 'open' }

    it 'is an open, with the IP, user agent and location' do
      expect(mailjet_event).to have_attributes(
        event_type: 'open', ip_address: '127.0.0.1', options: { 'geo' => 'US' },
        user_agent: 'Mozilla/5.0 (Windows NT 5.1; rv:11.0) Gecko Firefox/11.0'
      )
    end
  end

  context 'with the click event' do
    let(:fixture) { 'click' }

    it 'is a click, with the link' do
      expect(mailjet_event).to have_attributes(event_type: 'click', link: 'https://mailjet.com')
    end

    it 'keeps the IP, user agent and location of the click' do
      expect(mailjet_event).to have_attributes(
        ip_address: '127.0.0.1', options: { 'geo' => 'FR' },
        user_agent: start_with('Mozilla/5.0 (Windows NT 6.3; WOW64)')
      )
    end
  end

  context 'with the bounce event' do
    let(:fixture) { 'bounce' }

    it 'is a bounce, with its type and reason' do
      expect(mailjet_event).to have_attributes(
        event_type: 'bounce', delivery_event_type: 'Permanent', delivery_event_subtype: 'recipient',
        failure_reason: 'user unknown / Host or domain name not found'
      )
    end

    it 'keeps the bounce details as options' do
      expect(mailjet_event.options).to eq('error' => 'user unknown', 'comment' => 'Host or domain name not found',
                                          'error_related_to' => 'recipient', 'blocked' => false)
    end

    it 'is a transient bounce when it is not hard' do
      event['hard_bounce'] = false

      expect(mailjet_event.delivery_event_type).to eq('Transient')
    end
  end

  context 'with the blocked event' do
    let(:fixture) { 'blocked' }

    it 'is a rejection, with the error as the reason' do
      expect(mailjet_event).to have_attributes(event_type: 'reject', failure_reason: 'user unknown')
    end
  end

  context 'with the spam event' do
    let(:fixture) { 'spam' }

    it 'is a complaint, with the source as the reason' do
      expect(mailjet_event).to have_attributes(
        event_type: 'complaint', failure_reason: 'JMRPP', options: { 'source' => 'JMRPP' }, feedback_type: nil
      )
    end
  end

  context 'with an event Sincerely does not handle' do
    let(:fixture) { 'unsub' }

    it 'keeps its name as the type' do
      expect(mailjet_event).to have_attributes(event_type: 'unsub', options: nil, failure_reason: nil)
    end
  end

  context 'with an incomplete or odd payload' do
    let(:fixture) { 'bounce' }

    it 'reads the event name in any case' do
      event['event'] = 'BOUNCE'

      expect(mailjet_event.event_type).to eq('bounce')
    end

    it 'has no type, message id or timestamp without them' do
      event.except!('event', 'MessageID', 'time')

      expect(mailjet_event).to have_attributes(event_type: nil, message_id: nil, timestamp: nil)
    end

    it 'has no timestamp or bounce type when they are not what Mailjet sends' do
      event.merge!('time' => 'yesterday', 'hard_bounce' => 'yes')

      expect(mailjet_event).to have_attributes(timestamp: nil, delivery_event_type: nil)
    end

    it 'has no reason without the error and comment' do
      event.except!('error', 'comment')

      expect(mailjet_event.failure_reason).to be_nil
    end
  end

  describe 'processing by ProcessDeliveryEvent' do
    it_behaves_like 'events processed by ProcessDeliveryEvent', fixtures: 'mailjet_events', cases: {
      'sent' => ['accepted', 'delivered', nil, Sincerely::DeliveryEvent],
      'open' => ['delivered', 'opened', nil, Sincerely::EngagementEvent],
      'click' => ['opened', 'clicked', nil, Sincerely::EngagementEvent],
      'bounce' => ['accepted', 'bounced', 'user unknown / Host or domain name not found', Sincerely::DeliveryEvent],
      'blocked' => ['accepted', 'rejected', 'user unknown', nil],
      'spam' => ['delivered', 'complained', 'JMRPP', Sincerely::EngagementEvent],
      'unsub' => ['delivered', 'delivered', nil, nil]
    } do
      let(:processed_event) { described_class.new(payload) }
    end
  end
end
