# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sincerely::Templates::NotificationTemplate do
  let!(:email) { Sincerely::Templates::EmailLiquidTemplate.create!(name: 'Email') }
  let!(:sms) { Sincerely::Templates::SmsLiquidTemplate.create!(name: 'SMS', text_content: 'Hi') }
  let!(:custom_email) { CustomEmailTemplate.create!(name: 'Custom email') }
  let!(:push) { CustomPushTemplate.create!(name: 'Push') }

  # As a row written outside the models can be.
  def save_with_blank_type(template)
    template.type = ''
    template.save!(validate: false)
  end

  describe '.for_channel' do
    it "finds email templates, the app's own included" do
      expect(described_class.for_channel('email')).to contain_exactly(email, custom_email)
    end

    it 'finds SMS templates' do
      expect(described_class.for_channel('sms')).to contain_exactly(sms)
    end

    it 'finds the templates of several channels' do
      expect(described_class.for_channel('sms', 'push')).to contain_exactly(sms, push)
    end

    it 'can be chained to an ordered scope' do
      expect(described_class.order(created_at: :desc).for_channel('sms')).to contain_exactly(sms)
    end

    it 'leaves out a template saved with a blank type' do
      save_with_blank_type(email)

      expect(described_class.for_channel('email')).to contain_exactly(custom_email)
    end
  end

  describe '.class_for_channel' do
    it 'returns the class registered for the channel, not a subclass of it' do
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
      expect(described_class.channel_counts).to eq('email' => 2, 'sms' => 1, 'all' => 4)
    end

    it 'counts a template saved with a blank type only in all' do
      save_with_blank_type(email)

      expect(described_class.channel_counts).to eq('email' => 1, 'sms' => 1, 'all' => 4)
    end

    it 'runs a single query' do
      queries = []
      ActiveSupport::Notifications.subscribed(->(*, payload) { queries << payload[:sql] }, 'sql.active_record') do
        described_class.channel_counts
      end

      expect(queries.size).to eq(1)
    end
  end

  describe '.in_enabled_channels' do
    it 'leaves SMS templates out while SMS is disabled' do
      allow(Sincerely).to receive(:sms_enabled?).and_return(false)

      expect(described_class.in_enabled_channels).to contain_exactly(email, custom_email)
    end

    it 'includes SMS templates while SMS is enabled' do
      allow(Sincerely).to receive(:sms_enabled?).and_return(true)

      expect(described_class.in_enabled_channels).to contain_exactly(email, sms, custom_email)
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
