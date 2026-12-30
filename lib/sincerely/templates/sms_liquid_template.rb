# frozen_string_literal: true

require 'sincerely/renderers/liquid'
require 'sincerely/templates/notification_template'

module Sincerely
  module Templates
    class SmsLiquidTemplate < NotificationTemplate
      validates :text_content, presence: true

      def self.channel
        'sms'
      end

      def self.channel_enabled?
        Sincerely.sms_enabled?
      end

      register_channel

      def renderer
        Sincerely::Renderers::Liquid
      end
    end
  end
end
