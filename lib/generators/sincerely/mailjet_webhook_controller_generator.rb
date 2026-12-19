# frozen_string_literal: true

require_relative 'webhook_controller_generator'

module Sincerely
  module Generators
    class MailjetWebhookControllerGenerator < WebhookControllerGenerator
      source_root File.expand_path('../templates', __dir__)

      desc 'Generates a Mailjet webhook controller and a route file.'

      private

      def concern
        'Sincerely::Mixins::Webhooks::MailjetEvents'
      end
    end
  end
end
