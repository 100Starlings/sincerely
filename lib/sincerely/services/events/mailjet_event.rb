# frozen_string_literal: true

require_relative 'base_event'

module Sincerely
  module Services
    module Events
      # An event from Mailjet's Event API: one flat object per event. Its name maps to the
      # canonical types ProcessDeliveryEvent handles; any other name is kept, and ignored there.
      # Built from payloads it doesn't control, so missing or odd fields give nil, never an error.
      class MailjetEvent < BaseEvent
        EVENT_TYPES = {
          'sent' => 'delivery', 'open' => 'open', 'click' => 'click',
          'bounce' => 'bounce', 'blocked' => 'reject', 'spam' => 'complaint'
        }.freeze
        OPTION_FIELDS = {
          'sent' => %w[smtp_reply], 'open' => %w[geo], 'click' => %w[geo],
          'bounce' => %w[error comment error_related_to blocked], 'spam' => %w[source]
        }.freeze
        BOUNCE_TYPES = { true => 'Permanent', false => 'Transient' }.freeze

        attr_reader :event

        def initialize(event_payload)
          super()
          @event = event_payload
        end

        def event_type
          EVENT_TYPES.fetch(name, name.presence)
        end

        def notification_type
          'email'
        end

        def message_id
          event['MessageID']&.to_s.presence
        end

        def recipient
          event['email']
        end

        def timestamp
          Time.at(event['time']).utc if event['time'].is_a?(Numeric)
        end

        def delivery_system
          Sincerely::DeliverySystems::EmailMailjet::DELIVERY_SYSTEM
        end

        def options
          event.slice(*OPTION_FIELDS.fetch(name, [])).compact.presence
        end

        def delivery_event_type
          BOUNCE_TYPES[event['hard_bounce']]
        end

        def delivery_event_subtype
          event['error_related_to']
        end

        def ip_address
          event['ip']
        end

        def user_agent
          event['agent']
        end

        def link
          event['url']
        end

        def failure_reason
          reason = case name
                   when 'bounce' then [event['error'], event['comment']].compact_blank.join(' / ')
                   when 'blocked' then event['error']
                   when 'spam' then event['source']
                   end
          reason.presence
        end

        private

        def name
          event['event'].to_s.downcase
        end
      end
    end
  end
end
