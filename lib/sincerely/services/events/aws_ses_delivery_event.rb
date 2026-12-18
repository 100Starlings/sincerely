# frozen_string_literal: true

module Sincerely
  module Services
    module Events
      # A delivery carries only the fields every SES event has.
      class AwsSesDeliveryEvent < AwsSesEvent; end
    end
  end
end
