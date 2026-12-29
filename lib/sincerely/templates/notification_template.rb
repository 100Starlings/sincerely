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

        # The type column values of the channels' templates.
        def types_for(*channels)
          channels.map { |channel| class_for_channel(channel).name }
        end

        # Templates per channel, plus 'all'.
        def channel_counts
          counts = group(:type).count
          channel_classes.keys.index_with { |channel| counts.slice(*types_for(channel)).values.sum }
                         .merge('all' => counts.values.sum)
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
