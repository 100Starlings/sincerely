# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sincerely::SincerelyConfig do
  def options_with(value)
    described_class.new(delivery_methods: { 'email' => { 'options' => { 'secret' => value } } })
                   .delivery_methods.dig('email', 'options')
  end

  ['0123', 'a,b', 'true', 'no', 'null', '1.5'].each do |text|
    it "keeps #{text.inspect} as text" do
      expect(options_with(text)).to eq('secret' => text)
    end
  end

  it 'keeps the booleans written in the YAML' do
    expect(options_with(true)).to eq('secret' => true)
  end
end
