# frozen_string_literal: true

require 'rails_helper'

# rubocop:disable RSpec/MultipleMemoizedHelpers
# rubocop:disable Rails/TimeZone
describe Sincerely::Services::ProcessDeliveryEvent do
  # The common attributes come from the lets; the rest of the event contract answers nil unless given.
  def event_double(**attributes)
    common = { event_type:, notification_type: 'email', message_id:, recipient:, timestamp:, delivery_system: }
    instance_double(Sincerely::Services::Events::BaseEvent,
                    Sincerely::Services::Events::BaseEvent::CONTRACT.index_with(nil).merge(common, attributes))
  end

  describe '.call' do
    subject(:process) { described_class.call(event:) }

    let(:message_id) { '12345' }
    let(:recipient) { 'john@doe.com' }
    let(:timestamp) { '2024-07-01T00:40:02.012Z' }
    let(:timestamp_parsed) { Time.parse(timestamp) }
    let(:delivery_system) { 'aws_ses2' }
    let(:notification) { Notification.create(recipient:, notification_type: 'email', message_id:) }
    let(:options) { { 'userAgent' => 'agent' } }
    let(:event) { event_double }
    let(:failures) { [] }

    around do |example|
      subscriber = ActiveSupport::Notifications.subscribe('delivery_failed.sincerely') do |*, payload|
        failures << payload.slice(:state, :reason).merge(delivery_events: Sincerely::DeliveryEvent.count)
      end
      example.run
    ensure
      ActiveSupport::Notifications.unsubscribe(subscriber)
    end

    before do
      notification
      allow(Sincerely).to receive(:config)
        .and_return(instance_double(Sincerely::SincerelyConfig, notification_model_name: 'Notification'))
      process
    end

    context 'when send event' do
      let(:event_type) { 'send' }

      it 'updates the status' do
        expect(notification.reload.accepted?).to be true
      end
    end

    context 'when the caller shares the notifications' do
      subject(:process) { described_class.call(event:, notifications:) }

      let(:event_type) { 'delivery' }
      let(:notifications) { {} }

      before { allow(Notification).to receive(:find_by).and_call_original }

      it 'keeps the notification it found, by message id' do
        expect(notifications.fetch(message_id)).to eq(notification)
      end

      it 'reuses it for the next event of the message' do
        described_class.call(event: event_double(event_type: 'open'), notifications:)

        expect(Notification).not_to have_received(:find_by)
      end

      it 'remembers a message it did not send' do
        2.times { described_class.call(event: event_double(message_id: 'unknown'), notifications:) }

        expect(Notification).to have_received(:find_by).with(message_id: 'unknown', notification_type: 'email').once
      end
    end

    context 'when an SMS notification has the message id of an email event' do
      let(:event_type) { 'delivery' }
      let(:notification) { Notification.create(recipient:, notification_type: 'sms', message_id:) }

      it 'ignores the event' do
        expect(notification.reload).to be_draft
        expect(Sincerely::DeliveryEvent.count).to eq(0)
      end
    end

    context 'when the event has no notification type' do
      let(:event_type) { 'delivery' }
      let(:event) { event_double(notification_type: nil) }
      let(:notification) { Notification.create(recipient:, notification_type: 'sms', message_id:) }

      it 'matches the notification by message id only' do
        expect(notification.reload).to be_delivered
      end
    end

    context 'when the event has no message id' do
      let(:message_id) { nil }
      let(:event_type) { 'delivery' }

      it 'does not touch the notifications not sent yet' do
        expect(notification.reload).to be_draft
        expect(Sincerely::DeliveryEvent.count).to eq(0)
      end
    end

    { 'has no event type' => nil, 'has a type Sincerely does not handle' => 'unsub' }.each do |description, type|
      context "when the event #{description}" do
        let(:event_type) { type }

        it 'ignores the event' do
          expect(notification.reload).to be_draft
          expect(Sincerely::EngagementEvent.count + Sincerely::DeliveryEvent.count).to eq(0)
        end
      end
    end

    context 'when bounce event' do
      let(:event_type) { 'bounce' }
      let(:event) do
        event_double(options:, delivery_event_type: 'Permanent', delivery_event_subtype: 'General',
                     failure_reason: 'Permanent / General')
      end

      it 'updates the status and keeps the bounce type as the reason' do
        expect(notification.reload).to have_attributes(bounced?: true, error_message: 'Permanent / General')
      end

      it 'creates an event record' do
        expect(Sincerely::DeliveryEvent.first)
          .to(have_attributes(message_id:, delivery_system:, event_type:, recipient:, timestamp: timestamp_parsed,
                              options:, delivery_event_type: 'Permanent', delivery_event_subtype: 'General'))
      end

      it 'instruments delivery_failed once the event record is committed' do
        expect(failures).to contain_exactly(state: 'bounced', reason: 'Permanent / General', delivery_events: 1)
      end

      it 'does not instrument delivery_failed again for a repeated bounce' do
        described_class.call(event:)

        expect(failures.size).to eq(1)
      end

      context 'when another request already bounced the notification' do
        let(:notification) do
          Notification.create(recipient:, notification_type: 'email', message_id:).tap do |stale|
            Notification.find(stale.id).update_column(:delivery_state, 'bounced') # rubocop:disable Rails/SkipsModelValidations
            allow(Notification).to receive(:find_by).and_return(stale)
          end
        end

        it 'does not instrument delivery_failed again' do
          expect(failures).to be_empty
        end
      end

      context 'when the event record cannot be saved' do
        subject(:process) do
          described_class.call(event:)
        rescue ActiveRecord::RecordInvalid => e
          e
        end

        let(:notification) do
          allow(Sincerely::DeliveryEvent).to receive(:create!).and_raise(ActiveRecord::RecordInvalid)
          Notification.create(recipient:, notification_type: 'email', message_id:)
        end

        it 'raises and rolls back the state change without instrumenting delivery_failed' do
          expect(process).to be_a(ActiveRecord::RecordInvalid)
          expect(notification.reload).to have_attributes(draft?: true, error_message: nil)
          expect(failures).to be_empty
        end
      end

      context 'without a failure reason' do
        let(:event) { event_double }

        it 'still bounces the notification, without a reason' do
          expect(notification.reload).to have_attributes(bounced?: true, error_message: nil)
        end
      end

      context 'with a blank failure reason' do
        let(:event) { event_double(failure_reason: '') }
        let(:notification) do
          Notification.create(recipient:, notification_type: 'email', message_id:, error_message: 'earlier error')
        end

        it 'keeps the error message the notification already had' do
          expect(notification.reload).to have_attributes(bounced?: true, error_message: 'earlier error')
        end
      end
    end

    context 'when complaint event' do
      let(:event_type) { 'complaint' }
      let(:notification) do
        Notification.create(recipient:, notification_type: 'email', message_id:, delivery_state: 'delivered')
      end
      let(:event) { event_double(user_agent: 'agent', feedback_type: 'abuse', failure_reason: 'abuse') }

      it 'updates the status and keeps the feedback type as the reason' do
        expect(notification.reload).to have_attributes(complained?: true, error_message: 'abuse')
      end

      context 'when the delivery event has not arrived yet' do
        let(:notification) do
          Notification.create(recipient:, notification_type: 'email', message_id:, delivery_state: 'accepted')
        end

        it 'still marks it complained, keeping the reason and instrumenting delivery_failed' do
          expect(notification.reload).to have_attributes(complained?: true, error_message: 'abuse')
          expect(failures).to contain_exactly(a_hash_including(state: 'complained', reason: 'abuse'))
        end
      end

      context 'when the event record cannot be saved' do
        subject(:process) do
          described_class.call(event:)
        rescue ActiveRecord::RecordInvalid => e
          e
        end

        let(:notification) do
          allow(Sincerely::EngagementEvent).to receive(:create!).and_raise(ActiveRecord::RecordInvalid)
          Notification.create(recipient:, notification_type: 'email', message_id:, delivery_state: 'delivered')
        end

        it 'raises and rolls back the state change without instrumenting delivery_failed' do
          expect(process).to be_a(ActiveRecord::RecordInvalid)
          expect(notification.reload).to have_attributes(delivered?: true, error_message: nil)
          expect(failures).to be_empty
        end
      end

      it 'creates an event record' do
        expect(Sincerely::EngagementEvent.first)
          .to(have_attributes(message_id:, delivery_system:, event_type:, recipient:, timestamp: timestamp_parsed,
                              ip_address: nil, user_agent: 'agent', link: nil, feedback_type: 'abuse'))
      end
    end

    context 'when delivery event' do
      let(:event_type) { 'delivery' }

      it 'updates the status' do
        expect(notification.reload.delivered?).to be true
      end

      it 'does not instrument delivery_failed' do
        expect(failures).to be_empty
      end

      it 'creates an event record' do
        expect(Sincerely::DeliveryEvent.first)
          .to(have_attributes(message_id:, delivery_system:, event_type:, recipient:, timestamp: timestamp_parsed))
      end
    end

    context 'when reject event' do
      let(:event) { event_double(failure_reason: 'rejected') }
      let(:event_type) { 'reject' }

      it 'updates the status' do
        expect(notification.reload).to have_attributes(rejected?: true, error_message: 'rejected')
      end
    end

    context 'when open event' do
      let(:event_type) { 'open' }
      let(:notification) do
        Notification.create(recipient:, notification_type: 'email', message_id:, delivery_state: 'delivered')
      end
      let(:event) { event_double(ip_address: 'IP', user_agent: 'agent') }

      it 'updates the status' do
        expect(notification.reload.opened?).to be true
      end

      context 'when the delivery event has not arrived yet' do
        let(:notification) do
          Notification.create(recipient:, notification_type: 'email', message_id:, delivery_state: 'accepted')
        end

        it 'still marks it opened' do
          expect(notification.reload.opened?).to be true
        end
      end

      it 'creates an event record' do
        expect(Sincerely::EngagementEvent.first)
          .to(have_attributes(message_id:, delivery_system:, event_type:, recipient:, timestamp: timestamp_parsed,
                              ip_address: 'IP', user_agent: 'agent'))
      end
    end

    context 'when click event' do
      let(:event_type) { 'click' }
      let(:notification) do
        Notification.create(recipient:, notification_type: 'email', message_id:, delivery_state: 'delivered')
      end
      let(:event) { event_double(ip_address: 'IP', user_agent: 'agent', link: 'link') }

      it 'updates the status' do
        expect(notification.reload.clicked?).to be true
      end

      it 'creates an event record' do
        expect(Sincerely::EngagementEvent.first)
          .to(have_attributes(message_id:, delivery_system:, recipient:, timestamp: Time.parse(timestamp),
                              ip_address: 'IP', user_agent: 'agent', link: 'link'))
      end

      context 'with values longer than their columns' do
        let(:long_link) { "https://example.com/welcome?#{'utm_source=newsletter&' * 15}" }
        let(:long_user_agent) { 'Mozilla/5.0 (compatible) ' * 15 }
        let(:options) { { 'url' => long_link } }
        let(:event) { event_double(options:, ip_address: 'IP', user_agent: long_user_agent, link: long_link) }

        it 'truncates the strings of string columns to the column limit' do
          expect(Sincerely::EngagementEvent.first)
            .to have_attributes(link: long_link.truncate(255), user_agent: long_user_agent.truncate(255))
        end

        it 'keeps the options, the timestamp and the nils as they are' do
          expect(Sincerely::EngagementEvent.first)
            .to have_attributes(options: { 'url' => long_link }, timestamp: timestamp_parsed, feedback_type: nil)
        end
      end
    end
  end
end
# rubocop:enable RSpec/MultipleMemoizedHelpers
# rubocop:enable Rails/TimeZone
