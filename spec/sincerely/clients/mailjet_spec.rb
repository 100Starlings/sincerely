# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sincerely::Clients::Mailjet do
  subject(:client) { described_class.new(api_key: 'key', secret_key: 'secret') }

  let(:send_url) { 'https://api.mailjet.com/v3.1/send' }
  let(:message) { { From: { Email: 'app@example.com' }, To: [{ Email: 'jane@example.com' }], Subject: 'Hi' } }

  def respond_with(status, body)
    stub_request(:post, send_url).to_return(status:, body: body.is_a?(String) ? body : body.to_json)
  end

  def success(message_id = 288_230_376_151_711_744)
    { Messages: [{ Status: 'success', To: [{ Email: 'jane@example.com', MessageID: message_id }] }] }
  end

  def failed_message(*codes)
    errors = codes.map { |code| { StatusCode: code, ErrorMessage: "error #{code}" }.compact }
    { Messages: [{ Status: 'error', Errors: errors }] }
  end

  describe '#send_message' do
    it 'posts the message with Basic Auth and returns its MessageID as a string' do
      respond_with(200, success)

      expect(client.send_message(message)).to eq('288230376151711744')
      expect(a_request(:post, send_url).with(basic_auth: %w[key secret], body: { Messages: [message] }.to_json))
        .to have_been_made
    end

    it 'sends to another region when api_url is given, with or without a trailing slash' do
      stub_request(:post, 'https://api.us.mailjet.com/v3.1/send').to_return(body: success.to_json)

      described_class.new(api_key: 'key', secret_key: 'secret', api_url: 'https://api.us.mailjet.com/').send_message(message)

      expect(a_request(:post, 'https://api.us.mailjet.com/v3.1/send')).to have_been_made
    end

    [
      'http://api.mailjet.com', 'api.us.mailjet.com', 'https://', 'ftp://api.mailjet.com', 'https://api mailjet com'
    ].each do |api_url|
      it "raises a permanent error for the api_url #{api_url.inspect}" do
        expect { described_class.new(api_key: 'key', secret_key: 'secret', api_url:) }
          .to raise_error(Sincerely::DeliveryError::Permanent, /Invalid Mailjet api_url/)
      end
    end

    it 'uses the default region when api_url is blank' do
      respond_with(200, success)

      described_class.new(api_key: 'key', secret_key: 'secret', api_url: '').send_message(message)

      expect(a_request(:post, send_url)).to have_been_made
    end

    context 'when Mailjet answers with an error status' do
      it 'raises a permanent error with the root error message and the status' do
        respond_with(401, { ErrorMessage: 'API key authentication failure' })

        expect { client.send_message(message) }
          .to raise_error(Sincerely::DeliveryError::Permanent, 'API key authentication failure') { |error|
            expect(error.status).to eq(401)
          }
      end

      it 'raises a permanent error with the messages of each failed message' do
        respond_with(400, failed_message(400))

        expect { client.send_message(message) }.to raise_error(Sincerely::DeliveryError::Permanent, 'error 400')
      end

      it 'leaves blank error messages out' do
        respond_with(400, { Messages: [{ Errors: [{ ErrorMessage: '' }, { ErrorMessage: 'Invalid email' }] }] })

        expect { client.send_message(message) }.to raise_error(Sincerely::DeliveryError::Permanent, 'Invalid email')
      end

      [408, 429, 500, 503].each do |status|
        it "raises a transient error for #{status}" do
          respond_with(status, { ErrorMessage: 'try again' })

          expect { client.send_message(message) }.to raise_error(Sincerely::DeliveryError::Transient)
        end
      end

      it 'raises a permanent error for a redirect, as the api_url is wrong' do
        respond_with(302, '')

        expect { client.send_message(message) }.to raise_error(Sincerely::DeliveryError::Permanent, /302/)
      end

      it 'keeps the status and part of the body when it is not JSON' do
        respond_with(502, '<html>Bad gateway</html>')

        expect { client.send_message(message) }
          .to raise_error(Sincerely::DeliveryError::Transient, 'Mailjet answered 502: <html>Bad gateway</html>')
      end
    end

    context 'when a successful response reports a failed message' do
      {
        [500] => Sincerely::DeliveryError::Transient,
        [400] => Sincerely::DeliveryError::Permanent,
        [400, 500] => Sincerely::DeliveryError::Permanent,
        [500, nil] => Sincerely::DeliveryError::Permanent,
        [] => Sincerely::DeliveryError::Permanent
      }.each do |codes, error|
        it "raises #{error.name.demodulize.downcase} for status codes #{codes.inspect}" do
          respond_with(200, failed_message(*codes))

          expect { client.send_message(message) }.to raise_error(error)
        end
      end

      it 'leaves blank error messages out' do
        respond_with(200, { Messages: [{ Status: 'error', Errors: [{ ErrorMessage: '' }, { ErrorMessage: 'Bad' }] }] })

        expect { client.send_message(message) }.to raise_error(Sincerely::DeliveryError::Permanent, 'Bad')
      end
    end

    context 'when a successful response has no usable result' do
      {
        'is not JSON' => 'ok',
        'has no messages' => {},
        'has a message without a MessageID' => { Messages: [{ Status: 'success', To: [{ Email: 'jane@x.com' }] }] },
        'has a malformed recipient list' => { Messages: [{ Status: 'success', To: 'jane@example.com' }] },
        'has a message result that is not an object' => { Messages: [1] }
      }.each do |description, body|
        it "raises a permanent error when it #{description}" do
          respond_with(200, body)

          expect { client.send_message(message) }.to raise_error(Sincerely::DeliveryError::Permanent)
        end
      end
    end

    [
      Net::OpenTimeout, SocketError, Errno::ECONNREFUSED, OpenSSL::SSL::SSLError, Net::HTTPBadResponse
    ].each do |network_error|
      it "raises a transient error on #{network_error}, keeping it as the cause" do
        stub_request(:post, send_url).to_raise(network_error)

        expect { client.send_message(message) }.to raise_error(Sincerely::DeliveryError::Transient) { |error|
          expect(error.cause).to be_a(network_error)
        }
      end
    end
  end
end
