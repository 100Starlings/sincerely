# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sincerely::Services::Events::BaseEvent do
  it 'answers nil for every attribute of the contract' do
    event = described_class.new

    expect(described_class::CONTRACT.map { |attribute| event.public_send(attribute) }).to all(be_nil)
  end

  it 'includes the notification type in the contract' do
    expect(described_class::CONTRACT).to include(:notification_type)
  end
end
