# frozen_string_literal: true

module Sincerely
  module DeliverySystems
    # Sends a notification through a provider. Subclasses set DELIVERY_SYSTEM and implement
    # send_message, which sends the notification and returns the provider's message id.
    class Base
      class << self
        def call(notification:, options: nil)
          new(notification:, options:).deliver
        end
      end

      def initialize(notification:, options: nil)
        @notification = notification
        @template = notification.template
        @options = (options || {}).symbolize_keys
      end

      # DELIVERY_SYSTEM is read first, so an adapter without it fails before sending anything.
      def deliver
        delivery_system = self.class::DELIVERY_SYSTEM
        update_notification(send_message, delivery_system)
      end

      private

      attr_reader :notification, :template, :options

      def send_message
        raise NotImplementedError, "#{self.class} must implement send_message"
      end

      def attachments
        notification.delivery_options_hash.fetch('attachments', [])
      end

      def update_notification(message_id, delivery_system)
        notification.update(message_id:, delivery_system:, sent_at: Time.current)
      end
    end
  end
end
