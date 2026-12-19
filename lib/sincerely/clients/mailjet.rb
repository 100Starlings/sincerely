# frozen_string_literal: true

require 'json'
require 'net/http'
require 'openssl'

module Sincerely
  module Clients
    # Sends one message through Mailjet's Send API v3.1 and returns its MessageID. Failures raise
    # DeliveryError::Permanent or DeliveryError::Transient, so the app knows what is worth retrying.
    class Mailjet
      DEFAULT_API_URL = 'https://api.mailjet.com'
      SEND_PATH = '/v3.1/send'
      TIMEOUTS = { open_timeout: 5, write_timeout: 30, read_timeout: 30 }.freeze
      # Net::HTTPBadResponse (a malformed response, from a proxy for instance) is not a ProtocolError.
      NETWORK_ERRORS = [
        Timeout::Error, SocketError, SystemCallError, IOError, OpenSSL::SSL::SSLError, Net::ProtocolError,
        Net::HTTPBadResponse
      ].freeze

      # api_url: the API host, for accounts outside the default region (https://api.us.mailjet.com).
      def initialize(api_key:, secret_key:, api_url: nil)
        @api_key = api_key
        @secret_key = secret_key
        base_uri = http_uri(api_url.presence || DEFAULT_API_URL)
        raise DeliveryError::Permanent, "Invalid Mailjet api_url: #{api_url.inspect}" unless base_uri

        @uri = base_uri.merge(SEND_PATH)
      end

      def send_message(message)
        response = post(JSON.generate(Messages: [message]))
        status = response.code.to_i
        body = parse(response.body)
        raise http_error(status, body, response.body) unless status.between?(200, 299)

        message_id(status, body)
      end

      private

      # The URL only if it is HTTP(S) with a host: anything else would fail at send time, or send
      # the credentials over another protocol.
      def http_uri(url)
        uri = URI.parse(url)
        uri if uri.is_a?(URI::HTTP) && uri.host.present?
      rescue URI::InvalidURIError
        nil
      end

      def post(body)
        request = Net::HTTP::Post.new(@uri, 'Content-Type' => 'application/json')
        request.basic_auth(@api_key, @secret_key)
        request.body = body
        Net::HTTP.start(@uri.host, @uri.port, use_ssl: @uri.scheme == 'https', **TIMEOUTS) do |http|
          http.request(request)
        end
      rescue *NETWORK_ERRORS => e
        raise DeliveryError::Transient, "Mailjet could not be reached: #{e.message}"
      end

      # A success status can still carry a failed message, or no MessageID at all. A message
      # without an ID is permanent: the app must not send it again.
      def message_id(status, body)
        result = fetch_path(body, 'Messages', 0)
        unless result.is_a?(Hash)
          raise DeliveryError::Permanent.new("Mailjet answered #{status} without a message result", status:)
        end

        raise message_error(status, result) unless result['Status'] == 'success'

        id = fetch_path(result, 'To', 0, 'MessageID')
        raise DeliveryError::Permanent.new('Mailjet accepted the message without a MessageID', status:) if id.blank?

        id.to_s
      end

      def http_error(status, body, raw_body)
        message = error_messages(body).presence || "Mailjet answered #{status}: #{raw_body.to_s[0, 200]}"
        error_class(transient_status?(status)).new(message, status:)
      end

      # Transient only if every error is: retrying won't fix a validation error sent with a 500,
      # nor an error without a status code.
      def message_error(status, result)
        errors = Array(result['Errors']).grep(Hash)
        message = errors.pluck('ErrorMessage').compact_blank.join('; ')
        transient = errors.any? && errors.all? { |error| transient_status?(error['StatusCode'].to_i) }
        error_class(transient).new(message.presence || 'Mailjet rejected the message', status:)
      end

      # The messages of every error in the response: per message, and the one at the root.
      def error_messages(body)
        errors = Array(fetch_path(body, 'Messages')).flat_map { |result| Array(fetch_path(result, 'Errors')) }
        messages = errors.map { |error| fetch_path(error, 'ErrorMessage') } << fetch_path(body, 'ErrorMessage')
        messages.compact_blank.join('; ')
      end

      def transient_status?(status)
        status == 408 || status == 429 || (500..599).cover?(status)
      end

      def error_class(transient)
        transient ? DeliveryError::Transient : DeliveryError::Permanent
      end

      def parse(raw_body)
        json = JSON.parse(raw_body.to_s)
        json if json.is_a?(Hash)
      rescue JSON::ParserError
        nil
      end

      # Like Hash#dig, but nil instead of a TypeError when the response has an unexpected shape.
      def fetch_path(value, *path)
        path.reduce(value) do |current, key|
          case current
          when Hash then current[key]
          when Array then key.is_a?(Integer) ? current[key] : nil
          end
        end
      end
    end
  end
end
