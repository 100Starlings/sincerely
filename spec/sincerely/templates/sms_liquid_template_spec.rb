# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sincerely::Templates::SmsLiquidTemplate do
  it 'belongs to the SMS channel' do
    expect(described_class.new.channel).to eq('sms')
  end
end
