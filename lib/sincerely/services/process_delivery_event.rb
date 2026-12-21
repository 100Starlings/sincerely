# frozen_string_literal: true

module Sincerely
  module Services
    class ProcessDeliveryEvent
      delegate :event_type, :message_id, :recipient, :timestamp, :options, :delivery_system,
               to: :event

      class << self
        def call(event:)
          new(event:).call
        end
      end

      def initialize(event:)
        @event = event
      end

      def call
        return if notification.blank?

        # Locked and reloaded, so concurrent deliveries of the same event see each other's state
        # change, and in one transaction, so the state change and the event record commit together
        # and delivery_failed.sincerely only fires once both are saved.
        notification.with_lock { process_event }
      end

      private

      attr_reader :event

      def process_event
        case event_type.to_sym
        when :bounce
          transition(:set_bounced, error_message: bounce_reason)
          create_event
        when :complaint
          transition(:set_complained, error_message: event.feedback_type)
          create_event
        when :delivery
          transition(:set_delivered)
          create_event
        when :send
          transition(:set_accepted)
        when :reject
          transition(:set_rejected, error_message: event.rejection_reason)
        when :open
          transition(:set_opened)
          create_event
        when :click
          transition(:set_clicked)
          create_event
        end
      end

      def transition(event_name, **attributes)
        return unless notification.aasm.may_fire_event?(event_name)

        notification.assign_attributes(attributes)
        notification.aasm.fire!(event_name)
      end

      def bounce_reason
        options[:diagnostic_code].presence ||
          [event.delivery_event_type, event.delivery_event_subtype].compact_blank.join(' / ').presence
      end

      def create_event
        case event_type.to_sym
        when :bounce, :delivery
          Sincerely::DeliveryEvent.create!(
            message_id:, delivery_system:, event_type:, recipient:, timestamp:, options:,
            delivery_event_type: event.delivery_event_type, delivery_event_subtype: event.delivery_event_subtype
          )
        else
          Sincerely::EngagementEvent.create!(
            message_id:, delivery_system:, event_type:, recipient:, timestamp:, options:,
            ip_address: event.ip_address, user_agent: event.user_agent, link: event.link,
            feedback_type: event.feedback_type
          )
        end
      end

      def notification
        return @notification if defined?(@notification)

        @notification = Sincerely.notification_model.find_by(message_id:, notification_type: 'email')
      end
    end
  end
end
