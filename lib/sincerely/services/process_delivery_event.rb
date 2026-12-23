# frozen_string_literal: true

require 'sincerely/column_limit'

module Sincerely
  module Services
    class ProcessDeliveryEvent
      # How each handled event type changes the notification, and which event record it leaves.
      EVENTS = {
        'send' => { transition: :set_accepted },
        'reject' => { transition: :set_rejected },
        'delivery' => { transition: :set_delivered, record: :delivery },
        'bounce' => { transition: :set_bounced, record: :delivery },
        'complaint' => { transition: :set_complained, record: :engagement },
        'open' => { transition: :set_opened, record: :engagement },
        'click' => { transition: :set_clicked, record: :engagement }
      }.freeze
      private_constant :EVENTS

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
        return unless processable?
        return if notification.blank?

        # Locked and reloaded, so concurrent deliveries of the same event see each other's state
        # change, and in one transaction, so the state change and the event record commit together
        # and delivery_failed.sincerely only fires once both are saved.
        notification.with_lock { process_event }
      end

      private

      attr_reader :event

      # Checked before looking the notification up: a blank message id would match every
      # notification not sent yet (message_id IS NULL), and other event types are not handled.
      def processable?
        message_id.present? && EVENTS.key?(event_type.to_s)
      end

      def process_event
        handling = EVENTS.fetch(event_type.to_s)
        transition(handling[:transition], **failure_attributes)
        create_event(handling[:record]) if handling[:record]
      end

      def failure_attributes
        case event_type.to_s
        when 'bounce' then { error_message: bounce_reason }
        when 'complaint' then { error_message: event.feedback_type }
        when 'reject' then { error_message: event.rejection_reason }
        else {}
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

      def create_event(record)
        if record == :delivery
          create_record(Sincerely::DeliveryEvent,
                        delivery_event_type: event.delivery_event_type,
                        delivery_event_subtype: event.delivery_event_subtype)
        else
          create_record(Sincerely::EngagementEvent,
                        ip_address: event.ip_address, user_agent: event.user_agent, link: event.link,
                        feedback_type: event.feedback_type)
        end
      end

      # Strings are fitted into their columns: a long link or user agent would fail the insert on MySQL.
      def create_record(model, specific_attributes)
        attributes = { message_id:, delivery_system:, event_type:, recipient:, timestamp:, options: }
                     .merge(specific_attributes)
        model.create!(attributes.to_h { |name, value| [name, ColumnLimit.fit(model, name, value)] })
      end

      def notification
        return @notification if defined?(@notification)

        @notification = Sincerely.notification_model.find_by(message_id:, notification_type: 'email')
      end
    end
  end
end
