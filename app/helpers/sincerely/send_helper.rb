# frozen_string_literal: true

module Sincerely
  module SendHelper
    SEND_COPY = {
      'email' => {
        placeholder: 'Enter email addresses (separated by commas or spaces)...',
        hint: 'Type and press Enter, or paste multiple recipients separated by comma or space',
        prompt: 'Select an Email template...',
        empty: 'No Email templates yet',
        button: 'Send Emails'
      },
      'sms' => {
        placeholder: 'Enter mobile numbers with country code (e.g. +447700900123)...',
        hint: 'Type and press Enter, or paste multiple numbers with country and area code',
        prompt: 'Select an SMS template...',
        empty: 'No SMS templates yet',
        button: 'Send SMS'
      }
    }.freeze

    # The send form's texts for each channel the dashboard offers; send_form.js switches between them.
    def send_copy
      SEND_COPY.slice(*available_channels)
    end
  end
end
