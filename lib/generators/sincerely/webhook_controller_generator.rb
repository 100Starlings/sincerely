# frozen_string_literal: true

require 'rails/generators'

module Sincerely
  module Generators
    # Generates a delivery system's webhook controller, which includes the system's concern, and
    # routes its create action. Each subclass names the concern; this class is not a generator.
    class WebhookControllerGenerator < ::Rails::Generators::NamedBase
      hide!

      def copy_controller
        template('webhook_controller.rb.erb', "app/controllers/#{file_name}_controller.rb")
      end

      def routes_config
        insert_into_file 'config/routes.rb', after: 'Rails.application.routes.draw do' do
          "\n  resources :#{file_name}, only: :create"
        end
      end

      private

      def concern
        raise NotImplementedError, "#{self.class} must name the webhook concern"
      end
    end
  end
end
