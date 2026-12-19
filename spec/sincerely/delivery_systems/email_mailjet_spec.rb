# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sincerely::DeliverySystems::EmailMailjet do
  subject(:deliver) { described_class.call(notification:, options:) }

  let(:client) { instance_double(Sincerely::Clients::Mailjet, send_message: '288230376151711744') }
  let(:options) { { 'api_key' => 'key', 'secret_key' => 'secret' } }
  let(:template) do
    Sincerely::Templates::EmailLiquidTemplate.create(
      name: 'welcome', sender: 'App <no-reply@example.com>', subject: 'Hi {{ name }}',
      html_content: '<p>Hi {{ name }}</p>', text_content: 'Hi {{ name }}'
    )
  end
  let(:notification) do
    Notification.create(recipient: 'jane@example.com', notification_type: 'email', template:,
                        delivery_options: { template_data: { name: 'Jane' } })
  end

  def sent_message
    message = nil
    expect(client).to have_received(:send_message) { |argument| message = argument }
    message
  end

  before { allow(Sincerely::Clients::Mailjet).to receive(:new).and_return(client) }

  it 'builds the client from the options' do
    deliver

    expect(Sincerely::Clients::Mailjet).to have_received(:new).with(api_key: 'key', secret_key: 'secret', api_url: nil)
  end

  it 'sends the rendered email' do
    deliver

    expect(sent_message).to eq(
      From: { Email: 'no-reply@example.com', Name: 'App' }, To: [{ Email: 'jane@example.com' }],
      Subject: 'Hi Jane', TextPart: 'Hi Jane', HTMLPart: '<p>Hi Jane</p>'
    )
  end

  it 'passes the api_url on, for accounts in another region' do
    described_class.call(notification:, options: options.merge('api_url' => 'https://api.us.mailjet.com'))

    expect(Sincerely::Clients::Mailjet).to have_received(:new).with(hash_including(api_url: 'https://api.us.mailjet.com'))
  end

  it 'records the message id and marks the notification accepted' do
    deliver

    expect(notification.reload).to have_attributes(
      message_id: '288230376151711744', delivery_system: 'mailjet', sent_at: be_present, delivery_state: 'accepted'
    )
  end

  it 'can deliver an accepted notification again' do
    notification.update!(delivery_state: 'accepted')

    expect { deliver }.not_to raise_error
    expect(notification.reload).to be_accepted
  end

  it 'leaves empty parts out' do
    template.update!(text_content: nil)
    deliver

    expect(sent_message).not_to have_key(:TextPart)
  end

  context 'with inline attachments' do
    let(:notification) do
      Notification.create(
        recipient: 'jane@example.com', notification_type: 'email', template:,
        delivery_options: { attachments: [
          { variable: 'logo', filename: 'logo.svg', mime_type: 'image/svg+xml', content: '<svg></svg>' },
          { variable: 'photo', filename: 'photo.png', mime_type: 'image/png', content: "iVBO\nRw0K",
            encoding: 'base64' }
        ] }
      )
    end

    before do
      template.update!(html_content: '<img src="{{ logo }}"><img src="{{ photo }}">')
      deliver
    end

    it 'inlines each attachment with a content id' do
      expect(sent_message[:InlinedAttachments]).to contain_exactly(
        { ContentType: 'image/svg+xml', Filename: 'logo.svg', ContentID: 'att1', Base64Content: 'PHN2Zz48L3N2Zz4=' },
        { ContentType: 'image/png', Filename: 'photo.png', ContentID: 'att2', Base64Content: 'iVBORw0K' }
      )
    end

    it 'points each variable in the template at its part' do
      expect(sent_message[:HTMLPart]).to eq('<img src="cid:att1"><img src="cid:att2">')
    end
  end

  context 'with an attachment whose encoding is not lowercase or not a string' do
    ['BASE64', :base64].each do |encoding|
      it "keeps base64 content declared as #{encoding.inspect} as is" do
        notification.delivery_options[:attachments] =
          [{ variable: 'photo', filename: 'photo.png', mime_type: 'image/png', content: 'iVBORw0K', encoding: }]
        deliver

        expect(sent_message[:InlinedAttachments].first[:Base64Content]).to eq('iVBORw0K')
      end
    end
  end

  context 'with an address that is not usable' do
    [nil, '', 'foo', 'foo bar'].each do |address|
      it "rejects the sender #{address.inspect} without sending" do
        template.update!(sender: address)

        expect { deliver }.to raise_error(Sincerely::DeliveryError::Permanent, /Invalid sender address/)
        expect(client).not_to have_received(:send_message)
      end
    end

    it 'rejects the recipient without sending' do
      notification.update_column(:recipient, 'foo') # rubocop:disable Rails/SkipsModelValidations

      expect { deliver }.to raise_error(Sincerely::DeliveryError::Permanent, /Invalid recipient address/)
      expect(client).not_to have_received(:send_message)
    end
  end

  it 'raises a permanent error without the credentials' do
    expect { described_class.call(notification:, options: { 'api_key' => 'key' }) }
      .to raise_error(Sincerely::DeliveryError::Permanent, /api_key and secret_key/)
    expect(Sincerely::Clients::Mailjet).not_to have_received(:new)
  end

  it 'leaves the notification unsent when the client fails' do
    allow(client).to receive(:send_message).and_raise(Sincerely::DeliveryError::Transient, 'timed out')

    expect { deliver }.to raise_error(Sincerely::DeliveryError::Transient)
    expect(notification.reload).to have_attributes(sent_at: nil, delivery_state: 'draft')
  end
end
