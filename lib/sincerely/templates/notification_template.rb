# frozen_string_literal: true

require 'sincerely/renderers/liquid'

module Sincerely
  module Templates
    class NotificationTemplate < ::ActiveRecord::Base # rubocop:disable Rails/ApplicationRecord
      self.table_name = 'notification_templates'

      validates :name, presence: true

      def render(content_type, options = {})
        content = public_send("#{content_type}_content") || ''
        renderer.render(content, options&.stringify_keys)
      end

      # Liquid, so a template saved without a type renders like the email template it counts as.
      def renderer
        Sincerely::Renderers::Liquid
      end

      scope :for_channel, ->(*channels) { where(type: channels.flat_map { |channel| types_for(channel) }) }
      scope :in_enabled_channels, -> { for_channel(*enabled_channels) }

      # Email unless a subclass says otherwise, so a row saved without a type still counts as email.
      def self.channel
        'email'
      end

      def self.channel_classes
        [EmailLiquidTemplate, SmsLiquidTemplate].index_by(&:channel)
      end

      def self.class_for_channel(channel)
        channel_classes.fetch(channel)
      end

      def self.enabled_channels
        channels = channel_classes.keys
        Sincerely.sms_enabled? ? channels : channels - [SmsLiquidTemplate.channel]
      end

      # The type column values of a channel's templates, nil included for the default channel.
      def self.types_for(channel)
        types = [class_for_channel(channel).name]
        channel == NotificationTemplate.channel ? types + [nil] : types
      end

      # Templates per channel, plus 'all'.
      def self.channel_counts
        counts = group(:type).count
        channel_classes.keys.index_with { |channel| counts.values_at(*types_for(channel)).compact.sum }
                       .merge('all' => counts.values.sum)
      end

      def channel
        self.class.channel
      end

      def sms?
        channel == SmsLiquidTemplate.channel
      end
    end
  end
end
