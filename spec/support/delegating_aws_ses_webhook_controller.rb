# frozen_string_literal: true

require 'sincerely/mixins/webhooks/aws_ses_events'

# A host controller routed to another action, which delegates to create. Without CSRF
# protection, as nothing else would stop the request.
class DelegatingAwsSesWebhookController < ActionController::API
  include Sincerely::Mixins::Webhooks::AwsSesEvents

  def receive = create
end
