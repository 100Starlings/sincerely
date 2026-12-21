# frozen_string_literal: true

module Sincerely
  class SendController < ApplicationController
    MAX_RECIPIENTS = 50
    EMAIL_PATTERN = /\A[^@\s]+@[^@\s]+\z/
    RECIPIENT_DELIMITER = /[\s,;\n]+/

    private_constant :MAX_RECIPIENTS, :EMAIL_PATTERN, :RECIPIENT_DELIMITER

    def new
      @templates = available_templates
    end

    def create
      return render_error('Template not found') unless template
      if sms? && recipients.any? { |number| !DeliverySystems::SmsImiConnect::NUMBER.match?(number) }
        return render_error('Use international phone numbers such as +447700900123')
      end
      return render_error('No valid recipients provided') if recipients.empty?
      return render_error("Maximum #{MAX_RECIPIENTS} recipients allowed") if recipients.size > MAX_RECIPIENTS

      render json: send_results
    end

    def template_variables
      return render json: { variables: [] } unless template

      render json: { variables: extract_liquid_variables.uniq.sort }
    end

    private

    def available_templates
      scope = Templates::NotificationTemplate.order(:name)
      Sincerely.sms_enabled? ? scope : scope.where.not(type: Templates::SmsLiquidTemplate.name)
    end

    def sms?
      template.is_a?(Templates::SmsLiquidTemplate)
    end

    def template
      return @template if defined?(@template)

      @template = available_templates.find_by(id: params[:template_id] || params[:id])
    end

    def recipients
      @recipients ||= parse_recipients(params[:recipients])
    end

    def template_data
      @template_data ||= begin
        raw = params[:template_data]
        data = case raw
               when ActionController::Parameters then raw.to_unsafe_h
               when Hash then raw
               else {}
               end
        allowed_keys = extract_liquid_variables.uniq
        data.slice(*allowed_keys)
      end
    end

    def send_results
      results = { sent: 0, failed: 0, errors: [] }

      recipients.each { |recipient| process_recipient(recipient, results) }

      { success: true, sent: results[:sent], failed: results[:failed], errors: results[:errors].first(5) }
    end

    def process_recipient(recipient, results)
      notification = build_notification(recipient)

      if notification.save
        deliver_notification(notification, recipient, results)
      else
        record_failure(results, recipient, notification.errors.full_messages.join(', '))
      end
    end

    def build_notification(recipient)
      notification_model.new(
        recipient:,
        notification_type: sms? ? 'sms' : 'email',
        template_id: template.id,
        delivery_options: { template_data: }
      )
    end

    def deliver_notification(notification, recipient, results)
      notification.deliver
      results[:sent] += 1
    rescue StandardError => e
      # Not the message nor the recipient: an error's text can hold an email address.
      Rails.logger.error("Sincerely delivery failed for notification #{notification.id} (#{e.class})")
      record_failure(results, recipient, failure_message(e))
    end

    # Delivery errors are written for the user; any other error could expose internals.
    def failure_message(error)
      (error.message.presence if error.is_a?(DeliveryError)) || 'Delivery failed'
    end

    def record_failure(results, recipient, error)
      recipient = "***#{recipient.last(4)}" if sms?
      results[:failed] += 1
      results[:errors] << { recipient:, error: }
    end

    def render_error(message)
      render json: { success: false, error: message }, status: :unprocessable_entity
    end

    def parse_recipients(input)
      entries = input.to_s.split(RECIPIENT_DELIMITER).compact_blank.uniq
      sms? ? entries : entries.grep(EMAIL_PATTERN)
    end

    def extract_liquid_variables
      template_content.scan(/\{\{\s*([a-zA-Z_][a-zA-Z0-9_.]*?)[\s|}]/)
                      .flatten
                      .map { |v| v.split('.').first }
    end

    def template_content
      return template.text_content.to_s if sms?

      [template.subject, template.html_content, template.text_content].compact.join(' ')
    end
  end
end
