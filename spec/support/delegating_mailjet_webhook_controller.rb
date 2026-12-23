# frozen_string_literal: true

require 'sincerely/mixins/webhooks/mailjet_events'

# A host controller routed to another action, which delegates to create. Without CSRF
# protection, as nothing else would stop the request.
class DelegatingMailjetWebhookController < ActionController::API
  include Sincerely::Mixins::Webhooks::MailjetEvents

  def receive = create
end
