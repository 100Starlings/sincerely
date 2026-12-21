# frozen_string_literal: true

require 'net/http'
require 'json'

module Sincerely
  module DeliverySystems
    class SmsImiConnect
      NUMBER = /\A\+[1-9]\d{1,14}\z/
      ENDPOINT = URI('https://api.imiconnect.io/v2/messages')
      PENDING = 'sms_submission_unconfirmed'
      LIMITED = 'sms_rate_limited'

      class DeliveryError < Sincerely::Error; end
      class Rejected < DeliveryError; end
      class RateLimited < DeliveryError; end
      class Unconfirmed < DeliveryError; end

      def self.call(notification:, options: {})
        new(notification, options).deliver
      end

      def initialize(notification, options)
        @notification = notification
        @options = (options || {}).symbolize_keys
      end

      def deliver
        return true if notification.accepted?

        # Claim before HTTP. Hosts should deliver after their transaction commits.
        payload = claim
        message_id = submit(payload)
        notification.assign_attributes(message_id:, sent_at: Time.current, delivery_system: 'imi_connect',
                                       error_message: nil)
        notification.set_accepted!
      rescue Rejected
        record_failure('sms_rejected')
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

        sender = template.sender.presence || options[:sender]
        allowed = [options[:sender], *options[:allowed_senders]]
        raise DeliveryError, 'Invalid SMS sender' if sender.blank? || allowed.exclude?(sender)

        text = notification.render_content(:text)
        raise DeliveryError, 'Empty SMS' if text.blank?

        JSON.generate(from: sender, channel: 'sms', content: { type: 'text', text: },
                      to: [{ msisdn: [notification.recipient] }])
      end

      def submit(body)
        request = Net::HTTP::Post.new(ENDPOINT, 'Content-Type' => 'application/json', 'key' => options[:api_key])
        request.body = body
        settings = { use_ssl: true, open_timeout: 5, read_timeout: 10, write_timeout: 10, max_retries: 0 }
        response = Net::HTTP.start(ENDPOINT.host, ENDPOINT.port, **settings) { |http| http.request(request) }
        parse_response(response)
      rescue JSON::ParserError, IOError, SystemCallError, Timeout::Error, SocketError, OpenSSL::SSL::SSLError,
             Net::ProtocolError
        raise Unconfirmed, PENDING, cause: nil
      end

      def parse_response(response)
        case response.code.to_i
        when 429 then raise RateLimited, LIMITED
        when 408 then raise Unconfirmed, PENDING
        when 400..499 then raise Rejected, 'SMS rejected'
        when 200..299
          result = JSON.parse(response.body.to_s)
          id = result['messageId'] if result.is_a?(Hash) && result['status'] == 'queued'
          return id if id.is_a?(String) && id.present?
        end
        raise Unconfirmed, PENDING
      end

      def record_failure(error_message)
        notification.error_message = error_message
        notification.delivery_attempts = notification.delivery_attempts.to_i + 1
        error_message == 'sms_rejected' ? notification.set_rejected! : notification.save!
      end
    end
  end
end
