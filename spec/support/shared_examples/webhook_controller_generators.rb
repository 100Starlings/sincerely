# frozen_string_literal: true

# A delivery system's webhook controller generator: it writes a controller that includes the
# system's concern, and routes its create action.
RSpec.shared_examples 'a webhook controller generator' do |concern:|
  include Rails::Generators::Testing::Assertions

  let(:result) { run_generator(['provider_webhook']) }

  tests(described_class)
  destination(File.join(Dir.tmpdir, 'files'))

  before do
    prepare_destination
    FileUtils.mkdir_p(File.join(destination_root, 'config'))
    File.write(File.join(destination_root, 'config/routes.rb'), "Rails.application.routes.draw do \n end")
  end

  it 'creates the controller, including the concern' do
    expect(result).to include('create  app/controllers/provider_webhook_controller.rb')
    assert_file('app/controllers/provider_webhook_controller.rb') do |content|
      expect(content).to include('class ProviderWebhookController < ApplicationController')
      expect(content).to include("include #{concern}")
    end
  end

  it 'routes the create action to it' do
    expect(result).to include('insert  config/routes.rb')
    assert_file('config/routes.rb', /resources :provider_webhook, only: :create/)
  end
end
