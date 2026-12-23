# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sincerely do
  def configure(delivery_methods)
    allow(described_class).to receive(:config)
      .and_return(instance_double(Sincerely::SincerelyConfig, delivery_methods:))
  end

  describe 'SMS settings' do
    let(:adapter) { 'Sincerely::DeliverySystems::SmsImiConnect' }

    it 'are off without an SMS delivery method' do
      configure('email' => {})

      expect(described_class).to have_attributes(sms_enabled?: false, sms_sandbox?: false)
    end

    it 'require the credentials of the Webex Connect adapter' do
      configure('sms' => { 'delivery_system' => adapter, 'options' => { 'sandbox' => true, 'api_key' => 'key' } })

      expect(described_class).to have_attributes(sms_enabled?: false, sms_sandbox?: true)
    end

    it 'leave the options of a custom adapter to it' do
      configure('sms' => { 'delivery_system' => 'CustomSms' })

      expect(described_class).to have_attributes(sms_enabled?: true, sms_sandbox?: false)
    end
  end

  describe '.delivery_options' do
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
