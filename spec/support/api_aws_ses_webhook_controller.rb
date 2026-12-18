# frozen_string_literal: true

require 'sincerely/mixins/webhooks/aws_ses_events'

# A host controller without CSRF protection.
class ApiAwsSesWebhookController < ActionController::API
  include Sincerely::Mixins::Webhooks::AwsSesEvents
end
