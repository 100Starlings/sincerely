# frozen_string_literal: true

module Sincerely
  module ApplicationHelper
    CHANNELS = {
      'email' => { label: 'Email', icon: 'sincerely/mail' },
      'sms' => { label: 'SMS', icon: 'sincerely/message' }
    }.freeze

    def available_channels
      Templates::NotificationTemplate.enabled_channels
    end

    # An app's own template can be of a channel the dashboard doesn't know, such as push.
    def channel_label(channel)
      CHANNELS.dig(channel, :label) || channel.titleize
    end

    def channel_icon(channel)
      icon = CHANNELS.dig(channel, :icon)
      inline_svg(icon) if icon
    end

    def state_badge_class(state)
      case state.to_s
      when 'draft' then 'badge-draft'
      when 'accepted' then 'badge-accepted'
      when 'delivered' then 'badge-delivered'
      when 'opened' then 'badge-opened'
      when 'clicked' then 'badge-clicked'
      when 'bounced' then 'badge-bounced'
      when 'complained' then 'badge-complained'
      when 'rejected' then 'badge-rejected'
      when 'delayed' then 'badge-delayed'
      else 'badge-default'
      end
    end

    def inline_svg(name)
      return '' unless name.match?(%r{\A[a-z0-9_\-/]+\z}i) && name.exclude?('..')

      base = Sincerely::Engine.root.join('app', 'assets', 'images')
      path = base.join("#{name}.svg")
      return '' unless path.to_s.start_with?(base.to_s) && path.exist?

      raw path.read # rubocop:disable Rails/OutputSafety -- SVGs are read from the engine's own assets, not user input
    end

    def format_timestamp(time)
      return '-' unless time

      time.strftime('%b %d, %Y %H:%M:%S')
    end

    def event_timestamp(event)
      event.timestamp || event.created_at
    end

    def format_event_options(options)
      return nil if options.blank?

      JSON.pretty_generate(options)
    rescue JSON::GeneratorError
      options.to_s
    end

    def event_type_badge_class(event_type)
      case event_type.to_s.downcase
      when 'delivery', 'send' then 'badge-delivered'
      when 'open' then 'badge-opened'
      when 'click' then 'badge-clicked'
      when 'bounce', 'hard_bounce', 'soft_bounce' then 'badge-bounced'
      when 'complaint', 'spam_complaint' then 'badge-complained'
      when 'reject' then 'badge-rejected'
      when 'delay' then 'badge-delayed'
      else 'badge-default'
      end
    end
  end
end
