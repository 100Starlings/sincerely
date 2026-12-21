# frozen_string_literal: true

require_relative 'sms_imi_connect_client'

module Sincerely
  module DeliverySystems
    class SmsImiConnect
      NUMBER = /\A\+[1-9]\d{1,14}\z/
      ENDPOINT = URI('https://api.imiconnect.io/v2/messages')
      SANDBOX_ENDPOINT = URI('https://api.us.webexconnect.io/v1/sms/messages')
      PENDING = 'sms_submission_unconfirmed'
      LIMITED = 'sms_rate_limited'

      class DeliveryError < Sincerely::Error; end
      class Rejected < DeliveryError; end
      class RateLimited < DeliveryError; end
      class Unconfirmed < DeliveryError; end

      def self.sandbox?(value)
        case value
        when true, 'true' then true
        when false, 'false', nil then false
        else raise DeliveryError, 'SMS sandbox must be true or false'
        end
      end

      def self.call(notification:, options: {})
        new(notification, options).deliver
      end

      def initialize(notification, options)
        @notification = notification
        @options = (options || {}).symbolize_keys
        @sandbox = self.class.sandbox?(@options[:sandbox])
        @client = Client.new(api_key: @options[:api_key], sandbox: @sandbox,
                             api_version: @options[:api_version], region: @options[:region])
      end

      def deliver
        return true if notification.accepted?

        # Claim before HTTP. Hosts should deliver after their transaction commits.
        payload = claim
        message_id = @client.submit(payload)
        notification.assign_attributes(message_id:, sent_at: Time.current, delivery_system: provider,
                                       error_message: nil)
        notification.set_accepted!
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

      attr_reader :notification, :options

      def provider
        @sandbox ? 'imi_connect_sandbox' : 'imi_connect'
      end

      def claim
        raise DeliveryError, 'Save the SMS before delivery' unless notification.persisted?

        notification.with_lock do
          unless notification.draft? && [nil, LIMITED].include?(notification.error_message) && !notification.message_id
            raise DeliveryError, 'Check previous SMS submission before sending'
          end

          body = build_payload
          notification.update!(error_message: PENDING)
          body
        end
      end

      def build_payload
        template = notification.template
        unless notification.notification_type == 'sms' && template.is_a?(Templates::SmsLiquidTemplate)
          raise DeliveryError, 'SMS template required'
        end
        raise DeliveryError, 'Missing SMS API key' if options[:api_key].blank?
        raise DeliveryError, 'Invalid SMS number' unless NUMBER.match?(notification.recipient)
        if notification.delivery_options_hash['attachments'].present?
          raise DeliveryError, 'SMS cannot include attachments'
        end

        sender = @sandbox ? options[:sender] : (template.sender.presence || options[:sender])
        allowed = [options[:sender], *options[:allowed_senders]]
        raise DeliveryError, 'Invalid SMS sender' if sender.blank? || allowed.exclude?(sender)

        text = notification.render_content(:text)
        raise DeliveryError, 'Empty SMS' if text.blank?

        return v1_payload(sender, text) if @client.v1?

        JSON.generate(from: sender, channel: 'sms', content: { type: 'text', text: },
                      to: [{ msisdn: [notification.recipient] }])
      end

      def v1_payload(sender, text)
        limit = @sandbox ? 1024 : 4000
        raise DeliveryError, "SMS exceeds #{limit} characters" if text.length > limit

        type = text.ascii_only? ? 'text' : 'unicode'
        type = type.upcase if @sandbox
        JSON.generate(from: sender, to: notification.recipient, content: text, contentType: type)
      end

      def record_failure(error_message, rejected: false)
        notification.error_message = error_message
        notification.delivery_attempts = notification.delivery_attempts.to_i + 1
        rejected ? notification.set_rejected! : notification.save!
      end
    end
  end
end
