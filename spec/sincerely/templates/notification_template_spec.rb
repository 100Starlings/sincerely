# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sincerely::Templates::NotificationTemplate do
  let!(:email) { Sincerely::Templates::EmailLiquidTemplate.create!(name: 'Email') }
  let!(:sms) { Sincerely::Templates::SmsLiquidTemplate.create!(name: 'SMS', text_content: 'Hi') }
  let!(:push) { CustomPushTemplate.create!(name: 'Push') }

  describe '.for_channel' do
    it 'finds email templates' do
      expect(described_class.for_channel('email')).to contain_exactly(email)
    end

    it 'finds SMS templates' do
      expect(described_class.for_channel('sms')).to contain_exactly(sms)
    end
  end

  describe '.class_for_channel' do
    it 'returns the class registered for the channel' do
      expect(described_class.class_for_channel('email')).to eq(Sincerely::Templates::EmailLiquidTemplate)
      expect(described_class.class_for_channel('sms')).to eq(Sincerely::Templates::SmsLiquidTemplate)
    end
  end

  it 'keeps a single channel registry, which no class can replace' do
    expect(Sincerely::Templates::SmsLiquidTemplate.channel_classes).to equal(described_class.channel_classes)
    expect(described_class).not_to respond_to(:channel_classes=)
  end

  describe '.channel_counts' do
    it 'counts each channel the dashboard offers and all templates' do
      expect(described_class.channel_counts).to eq('email' => 1, 'sms' => 1, 'all' => 3)
    end
  end

  describe '.in_enabled_channels' do
    it 'leaves SMS templates out while SMS is disabled' do
      allow(Sincerely).to receive(:sms_enabled?).and_return(false)

      expect(described_class.in_enabled_channels).to contain_exactly(email)
    end

    it 'includes SMS templates while SMS is enabled' do
      allow(Sincerely).to receive(:sms_enabled?).and_return(true)

      expect(described_class.in_enabled_channels).to contain_exactly(email, sms)
    end
  end

  it 'cannot be saved itself, only its subclasses' do
    template = described_class.new(name: 'Untyped')

    expect(template).not_to be_valid
    expect(template.errors.full_messages).to eq(["Type can't be blank"])
  end

  it 'cannot be saved with itself as the type' do
    template = described_class.new(name: 'Base', type: described_class.name)

    expect(template).not_to be_valid
    expect(template.errors).to be_of_kind(:type, :exclusion)
  end

  it 'leaves the channel and the renderer to its subclasses' do
    expect { described_class.channel }.to raise_error(NotImplementedError, /must implement self.channel/)
    expect { described_class.new.renderer }.to raise_error(NotImplementedError, /must implement renderer/)
  end

  describe '#sms?' do
    it 'is true only for SMS templates' do
      expect([email, sms, push].map(&:sms?)).to eq([false, true, false])
    end
  end
end
