# frozen_string_literal: true

require 'sincerely/mixins/webhooks/aws_ses_events'

# A host controller that overrides the concern: create without calling super, and the
# configured options calling super.
class OverridingAwsSesWebhookController < ApplicationController
  include Sincerely::Mixins::Webhooks::AwsSesEvents

  def create
    render json: { message: 'custom' }
  end

  private

  def delivery_options
    super.merge(topic_arn: 'arn:aws:sns:region:123456789012:custom-topic')
  end
end
