# frozen_string_literal: true

require_relative 'base'
require_relative 'sms_imi_connect_client'

module Sincerely
  module DeliverySystems
    class SmsImiConnect < Base
      DELIVERY_SYSTEM = :imi_connect
      NUMBER = /\A\+[1-9]\d{1,14}\z/
      ENDPOINT = URI('https://api.imiconnect.io/v2/messages')
      SANDBOX_ENDPOINT = URI('https://api.us.webexconnect.io/v1/sms/messages')
      PENDING = 'sms_submission_unconfirmed'
      LIMITED = 'sms_rate_limited'

      DeliveryError = Sincerely::DeliveryError
      class Rejected < DeliveryError::Permanent; end
      class RateLimited < DeliveryError::Transient; end
      # Permanent although the cause may be temporary: the provider may already have queued the SMS,
      # so retrying could send it twice.
      class Unconfirmed < DeliveryError::Permanent; end

      def self.sandbox?(value)
        case value
        when true, 'true' then true
        when false, 'false', nil then false
        else raise DeliveryError::Permanent, 'SMS sandbox must be true or false'
        end
      end

      def initialize(notification:, options: nil)
        super
        @sandbox = self.class.sandbox?(@options[:sandbox])
        @client = Client.new(api_key: @options[:api_key], sandbox: @sandbox,
                             api_version: @options[:api_version], region: @options[:region])
      end

      def deliver
        return true if notification.accepted?

        super
      rescue Rejected => e
        record_failure(e.message, rejected: true)
        raise
      rescue RateLimited
        record_failure(LIMITED)
        raise
      rescue Unconfirmed
        record_failure(PENDING)
        raise
      end

      private

      def delivery_system
        @sandbox ? :imi_connect_sandbox : super
      end

      # Claim before HTTP. Hosts should deliver after their transaction commits.
      def send_message
        payload = claim
        @client.submit(payload)
      end

      def update_notification(message_id, delivery_system)
        notification.assign_attributes(message_id:, delivery_system:, sent_at: Time.current, error_message: nil)
        notification.set_accepted!
      end

      def claim
        raise DeliveryError::Permanent, 'Save the SMS before delivery' unless notification.persisted?

        notification.with_lock do
          unless notification.draft? && [nil, LIMITED].include?(notification.error_message) && !notification.message_id
            raise DeliveryError::Permanent, 'Check previous SMS submission before sending'
          end

          body = build_payload
          notification.update!(error_message: PENDING)
          body
        end
      end

      def build_payload
        template = notification.template # read again: the lock in claim reloads the notification
        unless notification.notification_type == 'sms' && template.is_a?(Templates::SmsLiquidTemplate)
          raise DeliveryError::Permanent, 'SMS template required'
        end
        raise DeliveryError::Permanent, 'Missing SMS API key' if options[:api_key].blank?
        raise DeliveryError::Permanent, 'Invalid SMS number' unless NUMBER.match?(notification.recipient)
        raise DeliveryError::Permanent, 'SMS cannot include attachments' if attachments.present?

        sender = @sandbox ? options[:sender] : (template.sender.presence || options[:sender])
        allowed = [options[:sender], *options[:allowed_senders]]
        raise DeliveryError::Permanent, 'Invalid SMS sender' if sender.blank? || allowed.exclude?(sender)

        text = notification.render_content(:text)
        raise DeliveryError::Permanent, 'Empty SMS' if text.blank?

        return v1_payload(sender, text) if @client.v1?

        JSON.generate(from: sender, channel: 'sms', content: { type: 'text', text: },
                      to: [{ msisdn: [notification.recipient] }])
      end

      def v1_payload(sender, text)
        limit = @sandbox ? 1024 : 4000
        raise DeliveryError::Permanent, "SMS exceeds #{limit} characters" if text.length > limit

        type = text.ascii_only? ? 'text' : 'unicode'
        type = type.upcase if @sandbox
        JSON.generate(from: sender, to: notification.recipient, content: text, contentType: type)
      end

      def record_failure(error_message, rejected: false)
        notification.error_message = error_message
        rejected ? notification.set_rejected! : notification.save!
      end
    end
  end
end
