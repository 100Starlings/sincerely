# frozen_string_literal: true

module Sincerely
  class << self
    def config
      @config ||= SincerelyConfig.new
    end

    def notification_model
      config.notification_model_name.constantize
    end

    def sms_enabled?
      method = config.delivery_methods&.dig('sms')
      return false if method.blank? || method['delivery_system'].blank?
      return true unless method['delivery_system'] == 'Sincerely::DeliverySystems::SmsImiConnect'

      method.dig('options', 'api_key').present? && method.dig('options', 'sender').present?
    end

    def sms_sandbox?
      method = config.delivery_methods&.dig('sms')
      return false unless method && method['delivery_system'] == DeliverySystems::SmsImiConnect.name

      DeliverySystems::SmsImiConnect.sandbox?(method.dig('options', 'sandbox'))
    end

    # Dashboard authentication hook
    attr_accessor :authenticate_with
  end

  class Error < StandardError; end
end
