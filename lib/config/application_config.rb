# frozen_string_literal: true

module Sincerely
  class << self
    def config
      @config ||= SincerelyConfig.new
    end

    def notification_model
      config.notification_model_name.constantize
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
