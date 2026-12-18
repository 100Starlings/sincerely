# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sincerely::DeliverySystems::Base do
  let(:notification) { Notification.create(recipient: 'john@doe.com', notification_type: 'email') }
  let(:delivery_system) do
    Class.new(described_class) do
      const_set(:DELIVERY_SYSTEM, :test_provider)

      private

      def send_message = 'provider-message-id'
    end
  end

  describe '.new' do
    it 'takes the options as optional, like .call' do
      delivery_system.new(notification:).deliver

      expect(notification.reload.message_id).to eq('provider-message-id')
    end
  end

  describe '.call' do
    it 'records the message id the subclass sends, its delivery system and when it was sent' do
      delivery_system.call(notification:, options: nil)

      expect(notification.reload).to have_attributes(
        message_id: 'provider-message-id', delivery_system: 'test_provider', sent_at: be_present
      )
    end

    it 'works without options' do
      delivery_system.call(notification:)

      expect(notification.reload.message_id).to eq('provider-message-id')
    end

    it 'requires subclasses to implement send_message' do
      expect { Class.new(described_class).call(notification:) }.to raise_error(NotImplementedError, /send_message/)
    end
  end
end
