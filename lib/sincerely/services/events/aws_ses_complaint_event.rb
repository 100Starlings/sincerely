# frozen_string_literal: true

module Sincerely
  module Services
    module Events
      class AwsSesComplaintEvent < AwsSesEvent
        def user_agent
          event.dig('complaint', 'userAgent')
        end

        def feedback_type
          event.dig('complaint', 'complaintFeedbackType')
        end
      end
    end
  end
end
