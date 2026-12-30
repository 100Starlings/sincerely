# frozen_string_literal: true

require 'sincerely/mixins/webhooks/mailjet_events'

# A host controller that overrides the concern: create without calling super, and the
# configured options calling super.
class OverridingMailjetWebhookController < ApplicationController
  include Sincerely::Mixins::Webhooks::MailjetEvents

  def create
    render json: { message: 'custom' }
  end

  private

  def delivery_options
    super.merge(webhook_password: 'custom-secret')
  end
end
