# frozen_string_literal: true

require 'net/http'
require 'json'
require_relative 'base'

module Sincerely
  module DeliverySystems
    class SmsImiConnect < Base
      class Client
        REGIONS = %w[au ca eu in sg uk us].freeze
        PATHS = { 'v1' => '/v1/sms/messages', 'v2' => '/v2/messages' }.freeze

        def initialize(api_key:, sandbox:, api_version: nil, region: nil)
          @api_key = api_key
          default_version = sandbox ? 'v1' : 'v2'
          @version = api_version.nil? ? default_version : api_version.to_s
          @endpoint = resolve_endpoint(sandbox, region&.to_s)
        end

        def v1?
          @version == 'v1'
        end

        def submit(body)
          request = Net::HTTP::Post.new(endpoint, 'Content-Type' => 'application/json')
          request[v1? ? 'Authorization' : 'key'] = @api_key
          request.body = body
          settings = { use_ssl: true, open_timeout: 5, read_timeout: 10, write_timeout: 10, max_retries: 0 }
          response = Net::HTTP.start(endpoint.host, endpoint.port, **settings) { |http| http.request(request) }
          parse_response(response)
        rescue JSON::ParserError, IOError, SystemCallError, Timeout::Error, SocketError, OpenSSL::SSL::SSLError,
               Net::ProtocolError
          raise Unconfirmed, PENDING, cause: nil
        end

        private

        attr_reader :endpoint

        def resolve_endpoint(sandbox, region)
          path = PATHS.fetch(@version) { raise DeliveryError, 'SMS api_version must be v1 or v2' }
          if sandbox
            raise DeliveryError, 'Webex sandbox only supports v1' unless v1?
            raise DeliveryError, 'Webex sandbox only supports the us region' unless region.nil? || region == 'us'

            return SANDBOX_ENDPOINT
          end

          return URI.join(ENDPOINT, path) if region.nil?
          raise DeliveryError, 'Unsupported Webex SMS region' unless REGIONS.include?(region)

          URI("https://api.#{region}.webexconnect.io#{path}")
        end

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

          queued = v1? ? (code == 202 && result.fetch('status', 'queued') == 'queued') : result['status'] == 'queued'
          id = result['messageId']
          return id if queued && id.is_a?(String) && id.present?

          raise Unconfirmed, PENDING
        end
      end
    end
  end
end
