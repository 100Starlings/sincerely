# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sincerely do
  describe '.delivery_options' do
    def configure(delivery_methods)
      allow(described_class).to receive(:config)
        .and_return(instance_double(Sincerely::SincerelyConfig, delivery_methods:))
    end

    it 'gives the options of the delivery method, with symbol keys' do
      configure('email' => { 'options' => { 'api_key' => 'key' } })

      expect(described_class.delivery_options(:email)).to eq(api_key: 'key')
    end

    {
      'no delivery method is configured' => nil,
      'the delivery method is not configured' => { 'sms' => { 'options' => { 'api_key' => 'key' } } },
      'the delivery method has no options' => { 'email' => { 'delivery_system' => 'EmailMailjet' } }
    }.each do |description, delivery_methods|
      it "is empty when #{description}" do
        configure(delivery_methods)

        expect(described_class.delivery_options(:email)).to eq({})
      end
    end
  end
end
