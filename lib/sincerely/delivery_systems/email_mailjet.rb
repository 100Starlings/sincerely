# frozen_string_literal: true

require 'base64'
require 'mail'
require_relative 'base'
require 'sincerely/clients/mailjet'

module Sincerely
  module DeliverySystems
    # Sends email through Mailjet's Send API v3.1. Mailjet has no event for an accepted send, so
    # the notification moves to accepted as soon as the API takes the message.
    class EmailMailjet < Base
      DELIVERY_SYSTEM = :mailjet

      private

      def send_message
        client.send_message(message)
      end

      def update_notification(...)
        notification.set_accepted if notification.may_set_accepted?
        super
      end

      def client
        api_key, secret_key = options.values_at(:api_key, :secret_key)
        if api_key.blank? || secret_key.blank?
          raise DeliveryError::Permanent, 'The Mailjet api_key and secret_key options are not configured'
        end

        Clients::Mailjet.new(api_key:, secret_key:, api_url: options[:api_url])
      end

      # Empty parts are left out: Mailjet rejects a blank TextPart or HTMLPart.
      def message
        cids = cid_by_variable
        {
          From: address(template.sender, 'sender'),
          To: [address(notification.recipient, 'recipient')],
          Subject: notification.render_subject,
          TextPart: notification.render_content(:text, cids),
          HTMLPart: notification.render_content(:html, cids),
          InlinedAttachments: inlined_attachments
        }.compact_blank
      end

      # Mail::Address parses "" and "foo" without raising, so a usable address needs both parts.
      def address(value, role)
        parsed = Mail::Address.new(value.to_s)
        raise invalid_address(role, value) if parsed.address.blank? || parsed.domain.blank?

        { Email: parsed.address, Name: parsed.display_name }.compact
      rescue Mail::Field::ParseError
        raise invalid_address(role, value)
      end

      def invalid_address(role, value)
        DeliveryError::Permanent.new("Invalid #{role} address: #{value.inspect}")
      end

      def inlined_attachments
        attachments.each_with_index.map do |attachment, index|
          {
            ContentType: attachment['mime_type'],
            Filename: attachment['filename'],
            ContentID: content_id(index),
            Base64Content: base64_content(attachment)
          }
        end
      end

      # Each attachment's variable in the template points at its inlined part.
      def cid_by_variable
        attachments.each_with_index.to_h { |attachment, index| [attachment['variable'], "cid:#{content_id(index)}"] }
      end

      def content_id(index)
        "att#{index + 1}"
      end

      # Matched like the mail gem does for SES, so 'BASE64' or :base64 aren't encoded twice.
      def base64_content(attachment)
        content = attachment['content'].to_s
        attachment['encoding'].to_s.casecmp?('base64') ? content.gsub(/\s/, '') : Base64.strict_encode64(content)
      end
    end
  end
end
