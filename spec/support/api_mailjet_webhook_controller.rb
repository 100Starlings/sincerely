# frozen_string_literal: true

require 'sincerely/mixins/webhooks/mailjet_events'

# A host controller without CSRF protection.
class ApiMailjetWebhookController < ActionController::API
  include Sincerely::Mixins::Webhooks::MailjetEvents
end
