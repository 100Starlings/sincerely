# frozen_string_literal: true

require_relative 'webhook_controller_generator'

module Sincerely
  module Generators
    class AwsSesWebhookControllerGenerator < WebhookControllerGenerator
      source_root File.expand_path('../templates', __dir__)

      desc 'Generates an AWS SES webhook controller and a route file.'

      private

      def concern
        'Sincerely::Mixins::Webhooks::AwsSesEvents'
      end
    end
  end
end
