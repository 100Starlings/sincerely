# frozen_string_literal: true

require 'sincerely/templates/notification_template'

# A template as an app defines it, of a channel the dashboard doesn't offer.
class CustomPushTemplate < Sincerely::Templates::NotificationTemplate
  def self.channel
    'push'
  end
end
