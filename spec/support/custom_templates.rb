# frozen_string_literal: true

require 'sincerely/renderers/liquid'
require 'sincerely/templates/email_liquid_template'

# Templates as an app defines them: one that inherits its channel and ones that set their own.
class CustomEmailTemplate < Sincerely::Templates::EmailLiquidTemplate; end

class CustomPushTemplate < Sincerely::Templates::NotificationTemplate
  def self.channel
    'push'
  end
end

class CustomSmsTemplate < Sincerely::Templates::NotificationTemplate
  def self.channel
    'sms'
  end

  def renderer
    Sincerely::Renderers::Liquid
  end
end
