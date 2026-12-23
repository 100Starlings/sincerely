# frozen_string_literal: true

require 'active_support/concern'
require 'active_support/security_utils'

require 'sincerely/services/process_delivery_event'
require 'sincerely/services/events/mailjet_event'

module Sincerely
  module Mixins
    module Webhooks
      # Receives Mailjet's Event API callbacks. Mailjet doesn't sign them, so the callback URL
      # carries Basic Auth credentials, checked against the webhook_username and webhook_password
      # options. With event grouping on, one request holds a batch of events.
      module MailjetEvents
        extend ActiveSupport::Concern

        # An event that can't be stored: reported and skipped, so the rest of the batch goes through.
        SKIPPED_EVENT_ERRORS = [
          ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique, ActiveRecord::ValueTooLong
        ].freeze
        private_constant :SKIPPED_EVENT_ERRORS

        included do
          # raise: false, so the mixin can be included in a controller without CSRF protection
          # (an ActionController::API one, for instance), where the callback does not exist.
          skip_before_action :verify_authenticity_token, only: [:create], raise: false
          # Checked before create, so a controller that overrides create still only gets
          # authenticated requests.
          before_action :verify_mailjet_request, only: [:create]
        end

        def create
          verify_mailjet_request
          return if performed?
          return head :bad_request unless events

          process_events
          head :ok
        end

        private

        # Runs once per request: as a before_action, so a create overridden without super is
        # covered, and from create itself, so an action that delegates to create is covered too.
        def verify_mailjet_request
          return if @mailjet_request_verified
          return reject_request('no webhook_username and webhook_password configured') unless credentials_configured?
          return reject_request('invalid credentials') unless authenticated?

          @mailjet_request_verified = true
        end

        # Without configured credentials, an empty user and password would match them.
        def credentials_configured?
          delivery_options[:webhook_username].present? && delivery_options[:webhook_password].present?
        end

        def authenticated?
          ActionController::HttpAuthentication::Basic.authenticate(request) do |username, password|
            secure_match?(username, delivery_options[:webhook_username]) &
              secure_match?(password, delivery_options[:webhook_password])
          end
        end

        def secure_match?(given, expected)
          ActiveSupport::SecurityUtils.secure_compare(given.to_s, expected.to_s)
        end

        def reject_request(reason)
          logger&.error("[Sincerely] Mailjet webhook rejected: #{reason}")
          head :unauthorized
        end

        # A single event, or an array of them with grouping on. Nil when the body is not that.
        def events
          return @events if defined?(@events)

          payload = JSON.parse(request.raw_post)
          payload = [payload] if payload.is_a?(Hash)
          @events = (build_events(payload) if payload.is_a?(Array) && payload.all?(Hash))
        rescue JSON::ParserError
          @events = nil
        end

        def build_events(payload)
          payload.map { |event| Sincerely::Services::Events::MailjetEvent.new(event) }
        end

        # One transaction, so an unexpected error rolls the batch back and Mailjet's retry finds no
        # partial work. Sorted by message id, so concurrent batches lock notifications in the same
        # order; stable, so a message's events keep their order.
        # The notifications are shared across the batch: see ProcessDeliveryEvent.
        def process_events
          notifications = {}
          Sincerely.notification_model.transaction do
            events.sort_by.with_index { |event, index| [event.message_id.to_s, index] }.each do |event|
              process_event(event, notifications)
            end
          end
        end

        # A savepoint per event: one that can't be stored is rolled back, state change included.
        # The rollback leaves the shared notification with that change pending, which the next
        # event's lock would refuse, so it is reloaded: same instance, the stored state.
        def process_event(event, notifications)
          Sincerely.notification_model.transaction(requires_new: true) do
            Sincerely::Services::ProcessDeliveryEvent.call(event:, notifications:)
          end
        rescue *SKIPPED_EVENT_ERRORS => e
          notifications.fetch(event.message_id, nil)&.reload
          Rails.error.report(e, handled: true, source: 'mailjet_webhook.sincerely',
                                context: { message_id: event.message_id, event_type: event.event_type })
        end

        def delivery_options
          Sincerely.delivery_options(:email)
        end
      end
    end
  end
end
