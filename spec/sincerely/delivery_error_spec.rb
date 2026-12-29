# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sincerely::DeliveryError do
  it 'is a Sincerely error with an optional status' do
    error = described_class::Permanent.new('rejected', status: 401)

    expect(error).to be_a(Sincerely::Error).and(have_attributes(message: 'rejected', status: 401))
  end

  it 'has no status when the provider gave none' do
    expect(described_class::Transient.new('timed out').status).to be_nil
  end
end
