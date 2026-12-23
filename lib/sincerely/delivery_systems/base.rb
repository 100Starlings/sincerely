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

      # delivery_system is read first, so an adapter without it fails before sending anything.
      def deliver
        sent_through = delivery_system
        update_notification(send_message, sent_through)
      end

      private

      attr_reader :notification, :template, :options

      # What is saved in the notification. Override it when it depends on the options.
      def delivery_system
        self.class::DELIVERY_SYSTEM
      end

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
