# frozen_string_literal: true

require 'net/http'
require 'json'

module Sincerely
  module DeliverySystems
    class SmsImiConnect
      class Client
        def initialize(api_key:, sandbox:)
          @api_key = api_key
          @sandbox = sandbox
        end

        def submit(body)
          endpoint = @sandbox ? SANDBOX_ENDPOINT : ENDPOINT
          request = Net::HTTP::Post.new(endpoint, 'Content-Type' => 'application/json')
          request[@sandbox ? 'Authorization' : 'key'] = @api_key
          request.body = body
          settings = { use_ssl: true, open_timeout: 5, read_timeout: 10, write_timeout: 10, max_retries: 0 }
          response = Net::HTTP.start(endpoint.host, endpoint.port, **settings) { |http| http.request(request) }
          parse_response(response)
        rescue JSON::ParserError, IOError, SystemCallError, Timeout::Error, SocketError, OpenSSL::SSL::SSLError,
               Net::ProtocolError
          raise Unconfirmed, PENDING, cause: nil
        end

        private

        def parse_response(response)
          case response.code.to_i
          when 429 then raise RateLimited, LIMITED
          when 408 then raise Unconfirmed, PENDING
          when 400..499 then raise Rejected, rejection_message(response)
          when 200..299
            result = JSON.parse(response.body.to_s)
            return accepted_id(result, response.code.to_i)
          end
          raise Unconfirmed, PENDING
        end

        # Never expose the raw body. Provider messages can echo request data.
        def rejection_message(response)
          summary = "SMS rejected (HTTP #{response.code.to_i})"
          result = JSON.parse(response.body.to_s)
          return summary unless result.is_a?(Hash)

          code = result['code'].to_s
          return summary unless code.match?(/\A[0-9]{4}\z/)

          details = "#{summary}, Webex #{code}"
          case code
          when '7001' then "#{details} (authentication failed)"
          when '7004'
            field = result['message'].to_s[/\b(from|to|contentType|content)\s*\z/, 1]
            field ? "#{details} (invalid parameter #{field})" : "#{details} (invalid parameter)"
          else details
          end
        rescue JSON::ParserError
          summary
        end

        def accepted_id(result, code)
          raise Unconfirmed, PENDING unless result.is_a?(Hash)

          status = result.fetch('status', @sandbox ? 'queued' : nil)
          id = result['messageId']
          return id if status == 'queued' && id.is_a?(String) && id.present? && (!@sandbox || code == 202)

          raise Unconfirmed, PENDING
        end
      end
    end
  end
end
