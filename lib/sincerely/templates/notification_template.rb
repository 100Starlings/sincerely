# frozen_string_literal: true

module Sincerely
  module Templates
    class NotificationTemplate < ::ActiveRecord::Base # rubocop:disable Rails/ApplicationRecord
      self.table_name = 'notification_templates'

      validates :name, presence: true
      validates :type, presence: true, exclusion: { in: [name] }

      def render(content_type, options = {})
        content = public_send("#{content_type}_content") || ''
        renderer.render(content, options&.stringify_keys)
      end

      def renderer
        raise NotImplementedError, "#{self.class} must implement renderer"
      end

      scope :for_channel, ->(*channels) { where(type: channels.flat_map { |channel| types_for(channel) }) }
      scope :in_enabled_channels, -> { for_channel(*enabled_channels) }

      # 'email', 'sms' or 'push', as in the notification_type of the notifications the template is for.
      def self.channel
        raise NotImplementedError, "#{self} must implement self.channel"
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

      # The type column values of a channel's templates.
      def self.types_for(channel)
        [class_for_channel(channel).name]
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
        channel == 'sms'
      end
    end
  end
end
