# frozen_string_literal: true

require 'rails_helper'

# rubocop:disable RSpec/MultipleMemoizedHelpers
# rubocop:disable Rails/TimeZone
describe Sincerely::Services::ProcessDeliveryEvent do
  describe '.call' do
    subject(:process) { described_class.call(event:) }

    let(:message_id) { '12345' }
    let(:recipient) { 'john@doe.com' }
    let(:timestamp) { '2024-07-01T00:40:02.012Z' }
    let(:timestamp_parsed) { Time.parse(timestamp) }
    let(:delivery_system) { 'aws_ses2' }
    let(:notification) { Notification.create(recipient:, notification_type: 'email', message_id:) }
    let(:options) { { 'userAgent' => 'agent' } }
    let(:event) do
      double(:event, event_type:, message_id:, recipient:, timestamp:, options: nil, delivery_system:) # rubocop:disable RSpec/VerifiedDoubles
    end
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
        double(:event, event_type:, message_id:, recipient:, timestamp:, delivery_system:, options:, # rubocop:disable RSpec/VerifiedDoubles
                       delivery_event_type: 'Permanent', delivery_event_subtype: 'General')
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

      context 'with a diagnostic code' do
        let(:options) { { diagnostic_code: 'smtp; 550 5.1.1 user unknown' } }

        it 'keeps the diagnostic code as the reason' do
          expect(notification.reload.error_message).to eq('smtp; 550 5.1.1 user unknown')
        end
      end

      context 'with a blank diagnostic code and bounce type' do
        let(:options) { { diagnostic_code: '' } }
        let(:event) do
          double(:event, event_type:, message_id:, recipient:, timestamp:, delivery_system:, options:, # rubocop:disable RSpec/VerifiedDoubles
                         delivery_event_type: '', delivery_event_subtype: '')
        end

        it 'keeps no reason' do
          expect(notification.reload.error_message).to be_nil
        end
      end
    end

    context 'when complaint event' do
      let(:event_type) { 'complaint' }
      let(:notification) do
        Notification.create(recipient:, notification_type: 'email', message_id:, delivery_state: 'delivered')
      end
      let(:event) do
        double(:event, event_type:, message_id:, recipient:, timestamp:, delivery_system:, options: nil, # rubocop:disable RSpec/VerifiedDoubles
                       ip_address: nil, user_agent: 'agent', link: nil, feedback_type: 'abuse')
      end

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
      let(:event) do
        double(:event, event_type:, message_id:, recipient:, timestamp:, delivery_system:, options: nil, # rubocop:disable RSpec/VerifiedDoubles
                       delivery_event_type: nil, delivery_event_subtype: nil)
      end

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
      let(:event) do
        instance_double(Sincerely::Services::Events::AwsSesRejectEvent,
                        event_type:, message_id:, rejection_reason: 'rejected')
      end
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
      let(:event) do
        double(:event, event_type:, message_id:, recipient:, timestamp:, delivery_system:, options: nil, # rubocop:disable RSpec/VerifiedDoubles
                       ip_address: 'IP', user_agent: 'agent', link: nil, feedback_type: nil)
      end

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
      let(:event) do
        double(:event, event_type:, message_id:, recipient:, timestamp:, delivery_system:, options: nil, # rubocop:disable RSpec/VerifiedDoubles
                       ip_address: 'IP', user_agent: 'agent', link: 'link', feedback_type: nil)
      end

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
        let(:event) do
          double(:event, event_type:, message_id:, recipient:, timestamp:, delivery_system:, options:, # rubocop:disable RSpec/VerifiedDoubles
                         ip_address: 'IP', user_agent: long_user_agent, link: long_link, feedback_type: nil)
        end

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
