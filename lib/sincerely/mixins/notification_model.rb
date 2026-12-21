# frozen_string_literal: true

require 'aasm'
require 'active_support/concern'
require_relative 'delivery_failure_event'
require 'sincerely/column_limit'

module Sincerely
  module Mixins
    module NotificationModel
      extend ActiveSupport::Concern

      # Only macros here; the length comes from the state machine.
      included do # rubocop:disable Metrics/BlockLength
        include AASM
        include DeliveryFailureEvent

        serialize :delivery_options, coder: JSON

        belongs_to :template, class_name: 'Sincerely::Templates::NotificationTemplate'

        validates :recipient, presence: true
        validates :notification_type, inclusion: { in: %w[email sms push] }

        normalizes :error_message, with: ->(message) { ColumnLimit.fit(self, :error_message, message.presence) }

        aasm column: :delivery_state do # rubocop:disable Metrics/BlockLength
          state :draft, initial: true
          state :accepted
          state :rejected
          state :delivered
          state :bounced
          state :complained
          state :delayed
          state :opened
          state :clicked

          # Terminal states: bounced, complained, rejected - no transitions allowed from these
          # Flow: draft -> accepted -> delivered -> opened -> clicked
          #                        \-> bounced (terminal)
          #                        \-> complained (terminal from accepted/delivered/opened/clicked)
          # Opening, clicking or complaining implies the email was delivered, so those transitions
          # also start from accepted: the delivery event may arrive late or not be published at all.

          event :set_accepted do
            transitions to: :accepted, from: [:draft]
          end

          event :set_rejected do
            transitions to: :rejected, from: %i[draft accepted]
          end

          event :set_delivered do
            transitions to: :delivered, from: %i[draft accepted delayed]
          end

          event :set_bounced do
            transitions to: :bounced, from: %i[draft accepted delivered delayed]
          end

          event :set_complained do
            transitions to: :complained, from: %i[accepted delivered opened clicked]
          end

          event :set_delayed do
            transitions to: :delayed, from: %i[draft accepted]
          end

          event :set_opened do
            transitions to: :opened, from: %i[accepted delivered]
          end

          event :set_clicked do
            transitions to: :clicked, from: %i[accepted delivered opened]
          end
        end
      end

      def render_content(content_type, extra_template_data = {})
        options = delivery_options_hash
        merged_template_data = (options['template_data'] || {}).merge(extra_template_data.stringify_keys)
        template.render(content_type, options.merge('template_data' => merged_template_data))
      end

      # The delivery options' subject wins over the template's; both can use the template_data variables.
      def render_subject
        options = delivery_options_hash
        template.renderer.render(options['subject'] || template.subject || '', options)
      end

      # Deep, so nested keys (attachments, template_data) are strings even when the options were
      # changed in place: an assignment goes through the JSON coder, an in-place change does not.
      def delivery_options_hash
        delivery_options&.deep_stringify_keys || {}
      end

      def deliver
        raise StandardError, "Delivery method not configured for #{notification_type}." if delivery_method.blank?

        if notification_type != 'sms' && template.is_a?(Templates::SmsLiquidTemplate)
          raise Sincerely::Error, 'SMS template requires SMS delivery'
        end

        increment!(:delivery_attempts) # rubocop:disable Rails/SkipsModelValidations
        call_delivery_method
      end

      private

      def delivery_method
        @delivery_method ||= Sincerely.config.delivery_methods&.fetch(notification_type, {})
      end

      def call_delivery_method
        class_name, options = delivery_method.values_at('delivery_system', 'options')
        klass = class_name.constantize
        klass.call(notification: self, options:)
      end
    end
  end
end
