# frozen_string_literal: true

module Sincerely
  module Services
    module Events
      # What ProcessDeliveryEvent reads from a delivery system's event. Each provider's adapter
      # subclasses it and overrides what its payload carries; everything else answers nil.
      class BaseEvent
        CONTRACT = %i[
          event_type message_id recipient timestamp delivery_system options
          delivery_event_type delivery_event_subtype
          ip_address user_agent link feedback_type
          failure_reason
        ].freeze

        # event_type is the canonical type: send, reject, delivery, bounce, complaint, open or click.
        # Any other type is ignored. failure_reason, why the notification failed, is answered only
        # by bounce, complaint and reject events, and is kept in the notification's error_message.
        CONTRACT.each { |name| define_method(name) { nil } }
      end
    end
  end
end
