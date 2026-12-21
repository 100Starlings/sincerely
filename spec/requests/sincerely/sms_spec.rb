# frozen_string_literal: true

require 'rails_helper'
require 'webmock/rspec'

RSpec.describe 'SMS delivery', type: :request do
  def gateway
    Sincerely::DeliverySystems::SmsImiConnect
  end

  let(:options) { { 'api_key' => 'fake', 'sender' => 'Example' } }
  let(:number) { '+447700900123' }
  let(:template) { Sincerely::Templates::SmsLiquidTemplate.create!(name: 'Greeting', text_content: 'Hi {{ name }}') }
  let(:notification) do
    Notification.create!(recipient: number, notification_type: 'sms', template:,
                         delivery_options: { template_data: { name: 'Sam' } })
  end
  let(:queued) { { status: 202, body: '{"status":"queued","messageId":"abc"}' } }

  before do
    allow(Sincerely.config).to receive(:delivery_methods).and_return(
      'sms' => { 'delivery_system' => gateway.name, 'options' => options }
    )
  end

  it 'renders and submits once, recording acceptance separately from delivery' do
    request = expected_request
    notification.deliver
    Notification.find(notification.id).deliver
    expect(request).to have_been_requested.once
    expect(notification.reload).to have_attributes(accepted_attributes)
  end

  def expected_request
    stub_request(:post, gateway::ENDPOINT).with(
      headers: { 'key' => 'fake', 'Content-Type' => 'application/json' },
      body: { from: 'Example', channel: 'sms', content: { type: 'text', text: 'Hi Sam' }, to: [{ msisdn: [number] }] }
    ).to_return(queued)
  end

  def accepted_attributes
    { delivery_state: 'accepted', message_id: 'abc', delivery_system: 'imi_connect',
      sent_at: be_present, error_message: nil }
  end

  it 'blocks attachments' do
    notification.update!(delivery_options: { attachments: ['file'] })
    expect { notification.deliver }.to raise_error(gateway::DeliveryError, /attachments/)
  end

  it 'rejects an invalid number from a Ruby caller' do
    notification.update!(recipient: 'local')
    expect { notification.deliver }.to raise_error(gateway::DeliveryError, /number/)
  end

  it 'does not send an SMS template through email' do
    allow(Sincerely.config).to receive(:delivery_methods).and_return('email' => { 'delivery_system' => 'Invalid' })
    notification.update!(notification_type: 'email')
    expect { notification.deliver }.to raise_error(Sincerely::Error, /SMS template/)
  end

  it 'exposes text variables in the manual send form' do
    get "/sincerely/send/template_variables/#{template.id}"
    expect(response.parsed_body).to eq('variables' => ['name'])
  end

  it 'rejects missing keys before submission' do
    options.clear
    expect { notification.deliver }.to raise_error(gateway::DeliveryError, /API key/)
  end

  it 'rejects an unapproved sender' do
    template.update!(sender: 'Other')
    expect { notification.deliver }.to raise_error(gateway::DeliveryError, /sender/)
  end

  it 'rejects a blank rendered body' do
    template.update!(text_content: '{{ missing }}')
    expect { notification.deliver }.to raise_error(gateway::DeliveryError, /Empty/)
  end

  it 'prevents email templates being submitted as SMS' do
    notification.update!(template: Sincerely::Templates::EmailLiquidTemplate.create!(name: 'Mail'))
    expect { notification.deliver }.to raise_error(gateway::DeliveryError, /template/)
  end

  it 'records a refusal without saving response details' do
    stub_request(:post, gateway::ENDPOINT).to_return(status: 403, body: 'sensitive')
    expect { notification.deliver }.to raise_error(gateway::Rejected)
    expect(notification.reload).to have_attributes(delivery_state: 'rejected', delivery_attempts: 1,
                                                   error_message: 'sms_rejected')
  end

  it 'permits a later retry after a rate limit' do
    stub_request(:post, gateway::ENDPOINT).to_return({ status: 429 }, queued)
    expect { notification.deliver }.to raise_error(gateway::RateLimited)
    expect { notification.deliver }.to change(notification, :delivery_state).from('draft').to('accepted')
  end

  ['invalid json', '{"status":"queued"}', '{"status":"unexpected"}'].each do |body|
    it "blocks a repeated submission after #{body}" do
      request = stub_request(:post, gateway::ENDPOINT).to_return(body:)
      expect { notification.deliver }.to raise_error(gateway::Unconfirmed)
      expect { notification.reload.deliver }.to raise_error(gateway::DeliveryError, /previous/)
      expect(request).to have_been_requested.once
    end
  end

  it 'keeps a reconciliation marker when the request times out' do
    stub_request(:post, gateway::ENDPOINT).to_timeout
    expect { notification.deliver }.to raise_error(gateway::Unconfirmed)
    expect(notification.reload.error_message).to eq(gateway::PENDING)
  end

  it 'retains the claim if the acceptance write fails' do
    stub_request(:post, gateway::ENDPOINT).to_return(queued)
    allow(notification).to receive(:set_accepted!).and_raise(ActiveRecord::StatementInvalid)
    expect { notification.deliver }.to raise_error(ActiveRecord::StatementInvalid)
    expect(notification.reload.error_message).to eq(gateway::PENDING)
  end

  it 'shows only the text fields' do
    get '/sincerely/templates/new', params: { channel: 'sms' }
    expect(response.body).to include('template[text_content]')
    expect(response.body).not_to include('template[html_content]')
  end

  it 'creates a template and escapes the preview' do
    post '/sincerely/templates', params: { channel: 'sms', template: { name: 'Test', text_content: '{{ name }}' } }
    expect(response).to have_http_status(:redirect)
    get "/sincerely/templates/#{Sincerely::Templates::SmsLiquidTemplate.last.id}/preview",
        params: { sample_data: '{"name":"<script>"}' }
    expect(response.body).to include('&lt;script&gt;')
  end

  it 'hides SMS when disabled' do
    template
    options.clear
    get '/sincerely/send'
    expect(response.body).not_to include('Greeting')
  end

  it 'blocks SMS when disabled' do
    options.clear
    post '/sincerely/send', params: { template_id: template.id, recipients: number }
    expect(response).to have_http_status(:unprocessable_entity)
  end

  it 'blocks SMS template creation while disabled' do
    options.clear
    post '/sincerely/templates', params: { channel: 'sms', template: { name: 'Test', text_content: 'Hi' } }
    expect(response).to have_http_status(:bad_request)
  end

  it 'ignores SES events for SMS records with a matching provider ID' do
    notification.update!(delivery_state: 'accepted', message_id: 'abc')
    event = Sincerely::Services::Events::AwsSesEvent.new('eventType' => 'Delivery', 'mail' => { 'messageId' => 'abc' })
    Sincerely::Services::ProcessDeliveryEvent.call(event:)
    expect(notification.reload).to be_accepted
  end

  it 'rejects mixed addresses before sending' do
    post '/sincerely/send', params: { template_id: template.id, recipients: "#{number},a@b.com" }
    expect(response).to have_http_status(:unprocessable_entity)
  end

  it 'deduplicates numbers and masks failed recipients' do
    stub_request(:post, gateway::ENDPOINT).to_return(queued, { status: 400 })
    post '/sincerely/send', params: { template_id: template.id, recipients: "#{number},#{number},+447700900124",
                                      template_data: { name: 'Sam' } }
    expect(response.parsed_body).to include('sent' => 1, 'failed' => 1)
    expect(response.body).to include('***0124')
  end
end
