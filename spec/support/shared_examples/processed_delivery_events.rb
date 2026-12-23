# frozen_string_literal: true

# A provider's events, built from real payloads, go through ProcessDeliveryEvent: an adapter that
# breaks the event contract fails here, even though the service specs use doubles. The including
# group builds processed_event from payload. Each case maps a fixture to the notification's state
# before and after, its error message and the event record it leaves, if any.
RSpec.shared_examples 'events processed by ProcessDeliveryEvent' do |fixtures:, cases:|
  let(:payload) { JSON.parse(File.read("spec/sincerely/fixtures/#{fixtures}/#{fixture}.json")) }
  let(:notification) do
    Notification.create!(recipient: 'recipient@example.com', notification_type: 'email',
                         message_id: processed_event.message_id, delivery_state: initial_state)
  end

  before do
    allow(Sincerely).to receive(:config)
      .and_return(instance_double(Sincerely::SincerelyConfig, notification_model_name: 'Notification'))
    notification
    Sincerely::Services::ProcessDeliveryEvent.call(event: processed_event)
  end

  cases.each do |name, (from, to, reason, record)|
    context "with the #{name} event" do
      let(:fixture) { name }
      let(:initial_state) { from }

      it(from == to ? "leaves the notification #{from}" : "moves the notification from #{from} to #{to}") do
        expect(notification.reload).to have_attributes(delivery_state: to, error_message: reason)
      end

      it(record ? "records it as #{record.name.demodulize}" : 'records no event') do
        models = [Sincerely::DeliveryEvent, Sincerely::EngagementEvent]

        expect(models.index_with(&:count)).to eq(models.index_with { |model| model == record ? 1 : 0 })
      end
    end
  end
end
