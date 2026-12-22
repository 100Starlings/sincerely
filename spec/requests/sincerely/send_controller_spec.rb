# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Sincerely::SendController', type: :request do
  let!(:template) do
    Sincerely::Templates::EmailLiquidTemplate.create!(
      name: 'Test Template',
      subject: 'Hello',
      sender: 'noreply@example.com',
      html_content: '<p>Hello</p>',
      text_content: 'Hello'
    )
  end

  describe 'GET /sincerely/send' do
    it 'offers a template saved without a type as email' do
      Sincerely::Templates::NotificationTemplate.create!(name: 'Untyped')
      get '/sincerely/send'

      expect(response.body).to include('<option data-channel="email" value="', 'Untyped')
    end
  end

  describe 'POST /sincerely/send' do
    context 'when recipients exceed the limit' do
      let(:too_many_recipients) do
        (1..51).map { |i| "user#{i}@example.com" }.join(', ')
      end

      it 'returns an error' do
        post '/sincerely/send', params: { recipients: too_many_recipients, template_id: template.id }

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body['error']).to include('Maximum 50 recipients')
      end
    end

    context 'when no valid recipients are provided' do
      it 'returns an error' do
        post '/sincerely/send', params: { recipients: 'not-an-email', template_id: template.id }

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body['error']).to include('No valid recipients')
      end
    end

    context 'when template is not found' do
      it 'returns an error' do
        post '/sincerely/send', params: { recipients: 'user@example.com', template_id: 999_999 }

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body['error']).to include('Template not found')
      end
    end

    context 'when the delivery fails' do
      let(:adapter) { class_double(Sincerely::DeliverySystems::EmailMailjet) }

      before do
        stub_const('FailingDeliverySystem', adapter)
        allow(Sincerely.config).to receive(:delivery_methods)
          .and_return('email' => { 'delivery_system' => 'FailingDeliverySystem' })
        allow(Rails.logger).to receive(:error)
      end

      def send_with(error)
        allow(adapter).to receive(:call).and_raise(error)
        post '/sincerely/send', params: { recipients: 'user@example.com', template_id: template.id }
        response.parsed_body['errors']
      end

      it 'shows the message of a delivery error' do
        errors = send_with(Sincerely::DeliveryError::Permanent.new('API key authentication failure', status: 401))

        expect(errors).to eq([{ 'recipient' => 'user@example.com', 'error' => 'API key authentication failure' }])
      end

      it 'shows a generic message for a delivery error without one' do
        expect(send_with(Sincerely::DeliveryError::Transient.new(''))).to match([include('error' => 'Delivery failed')])
      end

      it 'hides the message of any other error' do
        expect(send_with(StandardError.new('secret internals'))).to match([include('error' => 'Delivery failed')])
      end

      it 'logs the error class and the notification id, without the message or the recipient' do
        send_with(Sincerely::DeliveryError::Permanent.new('Invalid recipient address: "user@example.com"'))

        expect(Rails.logger).to have_received(:error).once.with(
          "Sincerely delivery failed for notification #{Notification.last.id} (Sincerely::DeliveryError::Permanent)"
        )
      end
    end
  end
end
