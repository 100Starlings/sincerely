# frozen_string_literal: true

require 'sincerely/templates/email_liquid_template'

# Templates as an app defines them: one that inherits its channel and one that sets its own.
class CustomEmailTemplate < Sincerely::Templates::EmailLiquidTemplate; end

class CustomPushTemplate < Sincerely::Templates::NotificationTemplate
  def self.channel
    'push'
  end
end
