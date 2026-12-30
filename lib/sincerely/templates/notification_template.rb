# frozen_string_literal: true

module Sincerely
  module Templates
    # A template of any channel. Subclasses implement self.channel and renderer; only they can be
    # saved, as the type column tells which one a template is.
    class NotificationTemplate < ::ActiveRecord::Base # rubocop:disable Rails/ApplicationRecord
      self.table_name = 'notification_templates'

      # The class the dashboard creates for each channel it offers. See register_channel.
      mattr_reader :channel_classes, instance_reader: false, default: {}

      validates :name, presence: true
      validates :type, presence: true, exclusion: { in: [name] }

      scope :for_channel, ->(*channels) { where(type: types_for(*channels)) }
      scope :in_enabled_channels, -> { for_channel(*enabled_channels) }

      class << self
        # 'email', 'sms' or 'push', as in the notification_type of the notifications the template is for.
        def channel
          raise NotImplementedError, "#{self} must implement self.channel"
        end

        # Whether the dashboard offers the channel.
        def channel_enabled?
          true
        end

        def class_for_channel(channel)
          channel_classes.fetch(channel)
        end

        def enabled_channels
          channel_classes.select { |_channel, template_class| template_class.channel_enabled? }.keys
        end

        # The type column values of the channels' templates. Asks the classes of the saved templates,
        # so an app's own subclasses count too, even when they are not loaded yet.
        def types_for(*channels)
          unscoped.distinct.pluck(:type).compact_blank.select { |type| channels.include?(sti_class_for(type).channel) }
        end

        # Templates per channel, plus 'all'.
        def channel_counts
          counts = group(:type).count
          by_channel = Hash.new(0)
          counts.each { |type, count| by_channel[sti_class_for(type).channel] += count if type.present? }
          channel_classes.keys.index_with { |channel| by_channel[channel] }.merge('all' => counts.values.sum)
        end

        private

        def register_channel
          channel_classes[channel] = self
        end
      end

      def render(content_type, options = {})
        content = public_send("#{content_type}_content") || ''
        renderer.render(content, options&.stringify_keys)
      end

      def renderer
        raise NotImplementedError, "#{self.class} must implement renderer"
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
