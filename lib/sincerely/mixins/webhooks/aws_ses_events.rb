# frozen_string_literal: true

require 'active_support/concern'
require 'aws-sdk-sns'

require 'sincerely/services/process_delivery_event'
require 'sincerely/services/events/aws_ses_event'

module Sincerely
  module Mixins
    module Webhooks
      module AwsSesEvents
        extend ActiveSupport::Concern

        included do
          # raise: false, so the mixin can be included in a controller without CSRF protection
          # (an ActionController::API one, for instance), where the callback does not exist.
          skip_before_action :verify_authenticity_token, only: [:create], raise: false
          # Checked before create, so a controller that overrides create still only gets genuine
          # messages from the configured topic.
          before_action :verify_sns_request, only: [:create]
        end

        def create
          verify_sns_request
          return if performed?

          case sns_message_type
          when 'SubscriptionConfirmation' then confirm_subscription
          when 'Notification' then process_notification
          end

          render json: { message: 'ok' }, status: :ok
        end

        private

        # Runs once per request: as a before_action, so a create overridden without super is
        # covered, and from create itself, so an action that delegates to create is covered too.
        def verify_sns_request
          return if @sns_request_verified

          verifier.authenticate!(request.raw_post)
          return head :forbidden unless trusted_topic?

          @sns_request_verified = true
        end

        def verifier
          @verifier ||= Aws::SNS::MessageVerifier.new
        end

        def posted_message_body
          @posted_message_body ||= JSON.parse(request.raw_post)
        end

        def sns_message_type
          posted_message_body['Type']
        end

        def topic_arn
          posted_message_body['TopicArn']
        end

        def token
          posted_message_body['Token']
        end

        def trusted_topic?
          expected_topic_arn = delivery_options[:topic_arn]

          if expected_topic_arn.blank?
            logger&.error('[Sincerely] SNS webhook rejected: no topic_arn configured for the email delivery method')
            return false
          end

          return true if topic_arn == expected_topic_arn

          logger&.error("[Sincerely] SNS webhook rejected: unexpected TopicArn #{topic_arn.inspect}")
          false
        end

        # Memoized, as the debug log and the event both read it.
        def event_payload
          return @event_payload if defined?(@event_payload)

          message = posted_message_body['Message']
          @event_payload = (JSON.parse(message) if message.present?)
        end

        # Empty when the email delivery method or its options are not configured, so the webhook
        # answers 403 (no topic_arn) instead of raising.
        def delivery_options
          (Sincerely.config.delivery_methods&.dig('email', 'options') || {}).symbolize_keys
        end

        def process_notification
          # Debug only: the payload holds the recipients' email addresses and IPs.
          logger&.debug { "[Sincerely] SNS notification: #{event_payload}" }
          event = Sincerely::Services::Events::AwsSesEvent.event_for(event_payload)
          Sincerely::Services::ProcessDeliveryEvent.call(event:)
        end

        def confirm_subscription
          client_options = delivery_options.slice(:region, :access_key_id, :secret_access_key)
          client = Aws::SNS::Client.new(**client_options)

          client.confirm_subscription(topic_arn:, token:)
        end
      end
    end
  end
end
