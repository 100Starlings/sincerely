# frozen_string_literal: true

require 'spec_helper'

# rubocop:disable RSpec/ExampleLength
RSpec.describe Sincerely::Services::Events::AwsSesEvent do
  subject(:aws_ses_event) { described_class.event_for(event) }

  context 'when send event' do
    let(:event) { JSON.parse(File.read('spec/sincerely/fixtures/aws_ses_events/send.json')) }

    it 'returns event properties' do
      expect(aws_ses_event).to have_attributes(
        event_type: 'send',
        notification_type: 'email',
        message_id: 'EXAMPLE7c191be45-e9aedb9a-02f9-4d12-a87d-dd0099a07f8a-000000',
        recipient: 'recipient@example.com',
        timestamp: Time.parse('2016-10-14T05:02:16.645Z')
      )
    end
  end

  context 'when bounce event' do
    let(:event) { JSON.parse(File.read('spec/sincerely/fixtures/aws_ses_events/bounce.json')) }

    it 'returns event properties' do
      expect(aws_ses_event).to have_attributes(
        event_type: 'bounce',
        message_id: 'EXAMPLE7c191be45-e9aedb9a-02f9-4d12-a87d-dd0099a07f8a-000000',
        recipient: 'recipient@example.com',
        timestamp: Time.parse('2017-08-05T00:41:02.669Z'),
        delivery_event_subtype: 'General',
        delivery_event_type: 'Permanent',
        options: {
          action: 'failed',
          status: '5.1.1',
          diagnostic_code: 'smtp; 550 5.1.1 user unknown'
        }
      )
    end

    it 'gives the diagnostic code as the failure reason' do
      expect(aws_ses_event.failure_reason).to eq('smtp; 550 5.1.1 user unknown')
    end

    context 'without bounced recipients' do
      before { event['bounce'].delete('bouncedRecipients') }

      it 'gives the bounce type and subtype as the failure reason' do
        expect(aws_ses_event).to have_attributes(
          options: { action: nil, status: nil, diagnostic_code: nil },
          failure_reason: 'Permanent / General'
        )
      end
    end

    context 'with a blank diagnostic code' do
      before { event['bounce']['bouncedRecipients'].first['diagnosticCode'] = '' }

      it 'gives the bounce type and subtype as the failure reason' do
        expect(aws_ses_event.failure_reason).to eq('Permanent / General')
      end
    end

    context 'without a diagnostic code or bounce type' do
      before do
        event['bounce']['bouncedRecipients'].first.delete('diagnosticCode')
        event['bounce'].merge!('bounceType' => '', 'bounceSubType' => '')
      end

      it 'gives no failure reason' do
        expect(aws_ses_event.failure_reason).to be_nil
      end
    end
  end

  context 'when complaint event' do
    let(:event) { JSON.parse(File.read('spec/sincerely/fixtures/aws_ses_events/complaint.json')) }

    it 'returns event properties' do
      expect(aws_ses_event).to have_attributes(
        event_type: 'complaint',
        message_id: 'EXAMPLE7c191be45-e9aedb9a-02f9-4d12-a87d-dd0099a07f8a-000000',
        recipient: 'recipient@example.com',
        timestamp: Time.parse('2017-08-05T00:41:02.669Z'),
        feedback_type: 'abuse',
        failure_reason: 'abuse',
        user_agent: 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) ' \
                    'Chrome/60.0.3112.90 Safari/537.36'
      )
    end
  end

  context 'when delivery event' do
    let(:event) { JSON.parse(File.read('spec/sincerely/fixtures/aws_ses_events/delivery.json')) }

    it 'returns event properties' do
      expect(aws_ses_event).to have_attributes(
        event_type: 'delivery',
        message_id: 'EXAMPLE7c191be45-e9aedb9a-02f9-4d12-a87d-dd0099a07f8a-000000',
        recipient: 'recipient@example.com',
        timestamp: Time.parse('2016-10-19T23:21:04.133Z'),
        options: nil,
        delivery_event_type: nil,
        failure_reason: nil
      )
    end
  end

  context 'when reject event' do
    let(:event) { JSON.parse(File.read('spec/sincerely/fixtures/aws_ses_events/reject.json')) }

    it 'returns event properties' do
      expect(aws_ses_event).to have_attributes(
        event_type: 'reject',
        message_id: 'EXAMPLE7c191be45-e9aedb9a-02f9-4d12-a87d-dd0099a07f8a-000000',
        recipient: 'sender@example.com',
        timestamp: Time.parse('2016-10-14T17:38:15.211Z'),
        rejection_reason: 'Bad content',
        failure_reason: 'Bad content'
      )
    end
  end

  context 'when open event' do
    let(:event) { JSON.parse(File.read('spec/sincerely/fixtures/aws_ses_events/open.json')) }

    it 'returns event properties' do
      expect(aws_ses_event).to have_attributes(
        event_type: 'open',
        message_id: 'EXAMPLE7c191be45-e9aedb9a-02f9-4d12-a87d-dd0099a07f8a-000000',
        recipient: 'recipient@example.com',
        timestamp: Time.parse('2017-08-09T22:00:19.652Z'),
        ip_address: '192.0.2.1',
        user_agent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 10_3_3 like Mac OS X) AppleWebKit/603.3.8 ' \
                    '(KHTML, like Gecko) Mobile/14G60'
      )
    end
  end

  context 'when click event' do
    let(:event) { JSON.parse(File.read('spec/sincerely/fixtures/aws_ses_events/click.json')) }

    it 'returns event properties' do
      expect(aws_ses_event).to have_attributes(
        event_type: 'click',
        message_id: 'EXAMPLE7c191be45-e9aedb9a-02f9-4d12-a87d-dd0099a07f8a-000000',
        recipient: 'recipient@example.com',
        timestamp: Time.parse('2017-08-09T23:51:25.570Z'),
        ip_address: '192.0.2.1',
        user_agent: 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) ' \
                    'Chrome/60.0.3112.90 Safari/537.36',
        link: 'http://docs.aws.amazon.com/ses/latest/DeveloperGuide/send-email-smtp.html',
        feedback_type: nil,
        failure_reason: nil
      )
    end
  end

  # Each SES event, built from a real payload, goes through ProcessDeliveryEvent: an adapter that
  # breaks the event contract fails here, even though the service specs use doubles.
  describe 'processing by ProcessDeliveryEvent' do
    let(:event) { JSON.parse(File.read("spec/sincerely/fixtures/aws_ses_events/#{fixture}.json")) }
    let(:notification) do
      Notification.create!(recipient: 'recipient@example.com', notification_type: 'email',
                           message_id: aws_ses_event.message_id, delivery_state: initial_state)
    end

    before do
      allow(Sincerely).to receive(:config)
        .and_return(instance_double(Sincerely::SincerelyConfig, notification_model_name: 'Notification'))
      notification
      Sincerely::Services::ProcessDeliveryEvent.call(event: aws_ses_event)
    end

    {
      'send' => ['draft', 'accepted', nil, nil],
      'reject' => ['draft', 'rejected', 'Bad content', nil],
      'delivery' => ['accepted', 'delivered', nil, Sincerely::DeliveryEvent],
      'bounce' => ['accepted', 'bounced', 'smtp; 550 5.1.1 user unknown', Sincerely::DeliveryEvent],
      'complaint' => ['delivered', 'complained', 'abuse', Sincerely::EngagementEvent],
      'open' => ['delivered', 'opened', nil, Sincerely::EngagementEvent],
      'click' => ['opened', 'clicked', nil, Sincerely::EngagementEvent]
    }.each do |name, (from, to, reason, record)|
      context "with the #{name} event" do
        let(:fixture) { name }
        let(:initial_state) { from }

        it "moves the notification from #{from} to #{to}" do
          expect(notification.reload).to have_attributes(delivery_state: to, error_message: reason)
        end

        it(record ? "records it as #{record.name.demodulize}" : 'records no event') do
          models = [Sincerely::DeliveryEvent, Sincerely::EngagementEvent]

          expect(models.index_with(&:count)).to eq(models.index_with { |model| model == record ? 1 : 0 })
        end
      end
    end
  end
end
# rubocop:enable RSpec/ExampleLength
