# frozen_string_literal: true

require 'sincerely/templates/notification_template'

module Sincerely
  module Templates
    class SmsLiquidTemplate < NotificationTemplate
      validates :text_content, presence: true

      def renderer
        Sincerely::Renderers::Liquid
      end
    end
  end
end
