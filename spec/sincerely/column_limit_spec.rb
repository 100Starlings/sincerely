# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sincerely::ColumnLimit do
  describe '.fit' do
    it 'truncates a string to the limit of its string column' do
      expect(described_class.fit(Notification, :error_message, 'x' * 300)).to eq("#{'x' * 252}...")
    end

    it 'keeps a string that fits its column' do
      expect(described_class.fit(Notification, :error_message, 'mailbox full')).to eq('mailbox full')
    end

    it 'keeps a string of a string column without a limit' do
      expect(described_class.fit(Notification, :recipient, 'x' * 300).length).to eq(300)
    end

    it 'keeps a string of a column that is not a string column' do
      expect(described_class.fit(Notification, :sent_at, 'x' * 300).length).to eq(300)
    end

    it 'keeps values that are not strings, such as a hash serialized into a text column' do
      options = { 'url' => 'x' * 300 }

      expect(described_class.fit(Notification, :delivery_options, options)).to be(options)
    end

    it 'keeps nil and values of unknown attributes' do
      expect(described_class.fit(Notification, :error_message, nil)).to be_nil
      expect(described_class.fit(Notification, :unknown, 'x' * 300).length).to eq(300)
    end
  end
end
