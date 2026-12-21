# frozen_string_literal: true

module Sincerely
  class << self
    def config
      @config ||= SincerelyConfig.new
    end

    def notification_model
      config.notification_model_name.constantize
    end

    # The options of a delivery method (email, sms, push), with symbol keys. Empty when the
    # method or its options are not configured, so callers can fail closed instead of raising.
    def delivery_options(notification_type)
      (config.delivery_methods&.dig(notification_type.to_s, 'options') || {}).symbolize_keys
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

  # Raised by a delivery system when a notification can't be sent. Permanent errors fail again
  # if retried (an invalid address, rejected credentials); transient ones may not (a rate limit,
  # a provider outage), so the app can decide between rejecting and retrying.
  class DeliveryError < Error
    attr_reader :status

    # status: the provider's HTTP status, when there is one.
    def initialize(message = nil, status: nil)
      super(message)
      @status = status
    end

    class Permanent < DeliveryError; end
    class Transient < DeliveryError; end
  end
end
