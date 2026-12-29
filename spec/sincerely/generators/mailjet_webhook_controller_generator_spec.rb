# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sincerely::Generators::MailjetWebhookControllerGenerator, type: :generator do
  it_behaves_like 'a webhook controller generator', concern: 'Sincerely::Mixins::Webhooks::MailjetEvents'
end
