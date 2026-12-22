# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sincerely::Templates::NotificationTemplate do
  let!(:email) { Sincerely::Templates::EmailLiquidTemplate.create!(name: 'Email') }
  let!(:sms) { Sincerely::Templates::SmsLiquidTemplate.create!(name: 'SMS', text_content: 'Hi') }
  let!(:untyped) { described_class.create!(name: 'Untyped') }

  describe '.for_channel' do
    it 'finds email templates, a template saved without a type included' do
      expect(described_class.for_channel('email')).to contain_exactly(email, untyped)
    end

    it 'finds SMS templates' do
      expect(described_class.for_channel('sms')).to contain_exactly(sms)
    end
  end

  describe '.channel_counts' do
    it 'counts each channel and all templates' do
      expect(described_class.channel_counts).to eq('email' => 2, 'sms' => 1, 'all' => 3)
    end
  end

  describe '.in_enabled_channels' do
    it 'leaves SMS templates out while SMS is disabled' do
      allow(Sincerely).to receive(:sms_enabled?).and_return(false)

      expect(described_class.in_enabled_channels).to contain_exactly(email, untyped)
    end

    it 'includes SMS templates while SMS is enabled' do
      allow(Sincerely).to receive(:sms_enabled?).and_return(true)

      expect(described_class.in_enabled_channels).to contain_exactly(email, sms, untyped)
    end
  end

  it 'treats a template saved without a type as email' do
    expect(untyped.channel).to eq('email')
  end

  it 'renders a template saved without a type with Liquid, as an email template' do
    untyped.update!(html_content: '<p>Hi {{ name }}</p>')

    expect(untyped.render(:html, 'template_data' => { 'name' => 'Ana' })).to eq('<p>Hi Ana</p>')
  end

  describe '#sms?' do
    it 'is true only for SMS templates' do
      expect([email, sms, untyped].map(&:sms?)).to eq([false, true, false])
    end
  end
end
