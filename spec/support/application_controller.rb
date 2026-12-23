# frozen_string_literal: true

# The host app's base controller, with CSRF protection on, so the webhook specs exercise the
# concern's exemption.
class ApplicationController < ActionController::Base
  protect_from_forgery with: :exception
  self.allow_forgery_protection = true
end
