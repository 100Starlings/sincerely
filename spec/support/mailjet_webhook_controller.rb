# frozen_string_literal: true

require 'sincerely/mixins/webhooks/mailjet_events'

class MailjetWebhookController < ApplicationController
  include Sincerely::Mixins::Webhooks::MailjetEvents
end
