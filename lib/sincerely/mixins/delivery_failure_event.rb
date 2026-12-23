# frozen_string_literal: true

require 'active_support/concern'

module Sincerely
  module Mixins
    # Instruments delivery_failed.sincerely when a notification becomes rejected, bounced or complained.
    module DeliveryFailureEvent
      extend ActiveSupport::Concern

      DELIVERY_FAILED_EVENT = 'delivery_failed.sincerely'
      FAILED_STATES = %w[rejected bounced complained].freeze

      included do
        # The failure is noted on save and instrumented on commit: saved changes only reflect
        # the last save, so a later save in the same transaction would otherwise hide it.
        after_save :note_delivery_failure, if: :delivery_failed_now?
        after_save_commit :instrument_delivery_failure, if: :delivery_failure_noted?
        after_rollback :clear_delivery_failure
      end

      private

      def failed_delivery_state?
        FAILED_STATES.include?(delivery_state)
      end

      def delivery_failed_now?
        saved_change_to_delivery_state? && failed_delivery_state?
      end

      def note_delivery_failure
        @delivery_failure_noted = true
      end

      def delivery_failure_noted?
        @delivery_failure_noted.present?
      end

      def clear_delivery_failure
        @delivery_failure_noted = false
      end

      def instrument_delivery_failure
        clear_delivery_failure
        return unless failed_delivery_state? && ActiveSupport::Notifications.notifier.listening?(DELIVERY_FAILED_EVENT)

        ActiveSupport::Notifications.instrument(
          DELIVERY_FAILED_EVENT,
          notification: self, notification_id: id, recipient:, template: template&.name,
          state: delivery_state, reason: error_message
        )
      rescue StandardError => e
        Rails.error.report(e, context: { notification_id: id }, source: DELIVERY_FAILED_EVENT)
        Rails.logger&.error("[Sincerely] #{DELIVERY_FAILED_EVENT} subscriber raised #{e.class}: #{e.message}")
      end
    end
  end
end
