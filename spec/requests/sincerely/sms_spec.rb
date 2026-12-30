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

  def expected_request(endpoint = gateway::ENDPOINT)
    stub_request(:post, endpoint).with(
      headers: { 'key' => 'fake', 'Content-Type' => 'application/json' },
      body: { from: 'Example', channel: 'sms', content: { type: 'text', text: 'Hi Sam' }, to: [{ msisdn: [number] }] }
    ) { |request| !request.headers.key?('Authorization') }.to_return(queued)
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

  context "with an app's own template class of the SMS channel" do
    let(:template) { CustomSmsTemplate.create!(name: 'Custom greeting', text_content: 'Hi {{ name }}') }

    it 'submits it like an SMS template' do
      request = expected_request
      notification.deliver
      expect(request).to have_been_requested.once
      expect(notification.reload).to have_attributes(accepted_attributes)
    end

    it 'does not send it through email' do
      allow(Sincerely.config).to receive(:delivery_methods).and_return('email' => { 'delivery_system' => 'Invalid' })
      notification.update!(notification_type: 'email')
      expect { notification.deliver }.to raise_error(Sincerely::Error, /SMS template/)
    end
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
                                                   error_message: 'SMS rejected (HTTP 403)')
  end

  it 'instruments delivery_failed.sincerely when the gateway refuses the SMS' do
    stub_request(:post, gateway::ENDPOINT).to_return(status: 403)
    payloads = delivery_failures { expect { notification.deliver }.to raise_error(gateway::Rejected) }
    expect(payloads).to contain_exactly(
      include(notification_id: notification.id, state: 'rejected', reason: 'SMS rejected (HTTP 403)')
    )
  end

  def delivery_failures(&)
    payloads = []
    ActiveSupport::Notifications.subscribed(->(event) { payloads << event.payload }, 'delivery_failed.sincerely', &)
    payloads
  end

  it 'permits a later retry after a rate limit' do
    stub_request(:post, gateway::ENDPOINT).to_return({ status: 429 }, queued)
    expect { notification.deliver }.to raise_error(gateway::RateLimited)
    expect { notification.deliver }.to change(notification, :delivery_state).from('draft').to('accepted')
    expect(notification.reload.delivery_attempts).to eq(2)
  end

  ['invalid json', '{"status":"queued"}', '{"status":"unexpected"}'].each do |body|
    it "blocks a repeated submission after #{body}" do
      request = stub_request(:post, gateway::ENDPOINT).to_return(body:)
      expect { notification.deliver }.to raise_error(gateway::Unconfirmed)
      expect { notification.reload.deliver }.to raise_error(gateway::DeliveryError, /previous/)
      expect(request).to have_been_requested.once
    end
  end

  {
    { status: 403 } => %i[Rejected Permanent],
    { status: 429 } => %i[RateLimited Transient],
    { status: 408 } => %i[Unconfirmed Permanent],
    { status: 500 } => %i[Unconfirmed Permanent],
    { status: 202, body: '{"status":"queued"}' } => %i[Unconfirmed Permanent],
    { status: 202, body: 'invalid json' } => %i[Unconfirmed Permanent]
  }.each do |response, (error, kind)|
    it "raises #{error}, a #{kind} delivery error with the HTTP status, after #{response}" do
      stub_request(:post, gateway::ENDPOINT).to_return(response)
      expect { notification.deliver }.to raise_error(gateway.const_get(error)) { |raised|
        expect(raised).to be_a(Sincerely::DeliveryError.const_get(kind)).and have_attributes(status: response[:status])
      }
    end
  end

  it 'raises a permanent delivery error for a configuration problem' do
    options.clear
    expect { notification.deliver }.to raise_error(Sincerely::DeliveryError::Permanent, /API key/)
  end

  it 'does not confirm a submission answered with a malformed response' do
    stub_request(:post, gateway::ENDPOINT).to_raise(Net::HTTPBadResponse)
    expect { notification.deliver }.to raise_error(gateway::Unconfirmed) { |error| expect(error.status).to be_nil }
    expect(notification.reload.error_message).to eq(gateway::PENDING)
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

  it 'shows the submission error on the notification page' do
    notification.update!(delivery_state: 'rejected', error_message: 'SMS rejected (HTTP 403)')
    get "/sincerely/notifications/#{notification.id}"
    expect(response.body.scan('SMS rejected (HTTP 403)').size).to eq(1)
    expect(response.body).to include("Recipient · #{number}")
  end

  it 'shows the template without email-only fields' do
    get "/sincerely/templates/#{template.id}"
    expect(response.body).to include('badge-channel', '<span class="detail-value">—</span>',
                                     '<span class="detail-value">Configured sender</span>')
    expect(response.body).not_to include('HTML Content')
  end

  it 'hides SMS when disabled' do
    template
    options.clear
    get '/sincerely/send'
    expect(response.body).not_to include('Greeting', 'data-channel="sms"')
  end

  it 'offers an SMS tab on the send page with the SMS templates' do
    template
    get '/sincerely/send'
    expect(response.body).to include('aria-pressed="false" data-channel="sms"', 'Greeting')
  end

  it 'leaves the sandbox warning out of production' do
    get '/sincerely/send'
    expect(response.body).not_to include('SMS sandbox')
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
    expect(response.parsed_body['errors']).to eq([{ 'recipient' => '***0124', 'error' => 'SMS rejected (HTTP 400)' }])
  end

  context 'with production v1' do
    before { options.merge!('sandbox' => false, 'api_version' => 'v1') }

    def v1_request(host, sender, content, type)
      stub_request(:post, "https://#{host}/v1/sms/messages").with(
        headers: { 'Authorization' => 'fake', 'Content-Type' => 'application/json' },
        body: { from: sender, to: number, content:, contentType: type }
      ) { |request| !request.headers.key?('Key') }
    end

    it 'uses the existing host by default and accepts a v1 response without status' do
      v1_request('api.imiconnect.io', 'Example', 'Hi Sam', 'text').to_return(status: 202, body: '{"messageId":"abc"}')
      notification.deliver
      expect(notification.reload).to have_attributes(accepted_attributes)
    end

    it 'honors regional routing and approved template senders for Unicode' do
      options.merge!('region' => 'uk', 'allowed_senders' => ['Other'])
      template.update!(sender: 'Other', text_content: 'Olá')
      v1_request('api.uk.webexconnect.io', 'Other', 'Olá', 'unicode').to_return(queued)
      notification.deliver
      expect(notification.reload).to be_accepted
    end

    it 'allows 4000 rendered characters' do
      notification.update!(delivery_options: { template_data: { name: 'x' * 3997 } })
      v1_request('api.imiconnect.io', 'Example', "Hi #{'x' * 3997}", 'text').to_return(queued)
      notification.deliver
      expect(notification.reload).to be_accepted
    end

    it 'rejects more than 4000 characters before claiming the notification' do
      notification.update!(delivery_options: { template_data: { name: 'x' * 3998 } })
      expect { notification.deliver }.to raise_error(gateway::DeliveryError, /4000/)
      expect(notification.reload.error_message).to be_nil
    end

    it 'does not treat a 200 response as v1 acceptance' do
      v1_request('api.imiconnect.io', 'Example', 'Hi Sam', 'text').to_return(status: 200, body: '{"messageId":"abc"}')
      expect { notification.deliver }.to raise_error(gateway::Unconfirmed)
    end
  end

  it 'supports explicit v2 on a regional endpoint' do
    options.merge!('api_version' => 'v2', 'region' => 'eu')
    request = expected_request('https://api.eu.webexconnect.io/v2/messages')
    notification.deliver
    expect(request).to have_been_requested.once
  end

  [
    { 'sandbox' => true, 'api_version' => 'v2' },
    { 'sandbox' => true, 'region' => 'uk' },
    { 'api_version' => 'v3' },
    { 'region' => 'us.example.com' }
  ].each do |invalid|
    it "rejects #{invalid.inspect} before claiming the notification" do
      options.merge!(invalid)
      expect { notification.deliver }.to raise_error(gateway::DeliveryError)
      expect(notification.reload.error_message).to be_nil
    end
  end

  context 'with Webex Connect sandbox enabled' do
    before do
      options['sandbox'] = true
      options['sender'] = '+15550000000'
    end

    def sandbox_request(content = 'Hi Sam', type = 'TEXT')
      stub_request(:post, 'https://api.us.webexconnect.io/v1/sms/messages').with(
        headers: { 'Authorization' => 'fake', 'Content-Type' => 'application/json' },
        body: { from: '+15550000000', to: number, content:, contentType: type }
      ) { |request| !request.headers.key?('Key') }
    end

    it 'uses the provisioned sender and records v1 acceptance' do
      template.update!(sender: 'Other')
      sandbox_request.to_return(status: 202, body: '{"messageId":"test-id"}')
      notification.deliver
      expect(notification.reload).to have_attributes(accepted_attributes.merge(delivery_system: 'imi_connect_sandbox',
                                                                               message_id: 'test-id'))
    end

    it 'sends Unicode content through the manual form' do
      options['api_version'] = 'v1'
      sandbox_request('Hi José', 'UNICODE').to_return(queued)
      post '/sincerely/send', params: { template_id: template.id, recipients: number, template_data: { name: 'José' } }
      expect(response.parsed_body).to include('sent' => 1, 'failed' => 0)
    end

    it 'warns that sandbox messages reach real phones' do
      get '/sincerely/send'
      expect(response.body).to include('SMS sandbox', 'verified numbers')
    end

    it 'hides the sandbox warning without credentials' do
      options.merge!('api_key' => nil, 'sender' => nil)
      get '/sincerely/send'
      expect(response.body).not_to include('SMS sandbox')
    end

    it 'checks the length after rendering' do
      notification.update!(delivery_options: { template_data: { name: 'x' * 1022 } })
      expect { notification.deliver }.to raise_error(gateway::DeliveryError, /1024/)
    end

    it 'reports authentication failures without echoing the response message' do
      sandbox_request.to_return(status: 403, body: '{"code":"7001","message":"private details"}')
      message = 'SMS rejected (HTTP 403), Webex 7001 (authentication failed)'
      expect { notification.deliver }.to raise_error(gateway::Rejected, message)
      expect(notification.reload.error_message).to eq(message)
    end

    it 'identifies an invalid field without exposing request data' do
      sandbox_request.to_return(status: 400, body: '{"code":7004,"message":"private details: contentType"}')
      message = 'SMS rejected (HTTP 400), Webex 7004 (invalid parameter contentType)'
      expect { notification.deliver }.to raise_error(gateway::Rejected, message)
      expect(notification.reload.error_message).to eq(message)
    end

    it 'does not fall back to v2 after a sandbox refusal' do
      sandbox_request.to_return(status: 403)
      expect { notification.deliver }.to raise_error(gateway::Rejected)
      expect(notification.reload).to be_rejected
    end

    it 'blocks a second attempt after a response without a message ID' do
      sandbox_request.to_return(status: 202, body: '{}')
      expect { notification.deliver }.to raise_error(gateway::Unconfirmed)
      expect { notification.reload.deliver }.to raise_error(gateway::DeliveryError, /previous/)
    end

    it 'fails closed for an invalid setting' do
      options['sandbox'] = 'typo'
      expect { notification.deliver }.to raise_error(gateway::DeliveryError, /sandbox/)
    end
  end
end
