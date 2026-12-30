# Sincerely
[SMS setup and architecture guide](docs/sms.md)

## Introduction
Sincerely is a Rails engine for sending email through Amazon SES or Mailjet, and SMS through Webex Connect (IMI Connect).

## Table of Contents
1. [Installation](#installation)
2. [Getting Started](#getting-started)
3. [Configuration](#configuration)
4. [Usage](#usage)
5. [Notification model](#notification-model)
6. [Notification states](#notification-states)
7. [Callbacks](#callbacks)
8. [Delivery failure event](#delivery-failure-event)
9. [Upgrading](#upgrading)
10. [How to Run Tests](#how-to-run-tests)
11. [Guide for Contributing](#guide-for-contributing)
12. [How to Contact Us](#how-to-contact-us)
13. [License](#license)

## Installation
Sincerely works with Rails 7.1 onwards. Run:
```bash
bundle add sincerely
```

## Getting Started

1. First, you need to run the install generator, which will create the `config/sincerely.yml` initializer file for you:
```bash
rails g sincerely:install
```

2. You need to generate and run a migration to create the `notifications` and `notification_templates` tables and the `Notification` and the `NotificationTemplate` model:
```bash
rails g sincerely:migration Notification

rails db:migrate
```

If your notifications table was created by an earlier version of the generator, add the index on `message_id` that delivery events look notifications up by:
```ruby
class AddMessageIdIndexToNotifications < ActiveRecord::Migration[7.1]
  def change
    add_index :notifications, :message_id
  end
end
```

3. If you want to enable event callbacks you need to run the `events` task to create the `sincerely_delivery_events` and `sincerely_engagements_events` tables and the `Sincerely::DeliveryEvent` and `Sincerely::EngagementEvent` models:
```bash
rails g sincerely:events

rails db:migrate
```

## Configuration
1. You need to set the notification model generated in the previous step by setting the `notification_model_name` option in the `config/sincerely.yml` file:

```
# config/sincerely.yml
defaults: &defaults
  notification_model_name: Notification
```

2. You need to set the delivery system for each delivery method (email/sms/push) in the `delivery_methods` option of the `config/sincerely.yml` file. Email can be sent through Amazon SES (`Sincerely::DeliverySystems::EmailAwsSes`) or Mailjet (`Sincerely::DeliverySystems::EmailMailjet`), one of them per app. SMS is optional and sent through Webex Connect, also called IMI Connect (`Sincerely::DeliverySystems::SmsImiConnect`).

### Amazon SES

```
# config/sincerely.yml
defaults: &defaults
  delivery_methods:
    email:
      delivery_system: Sincerely::DeliverySystems::EmailAwsSes
      options:
        region: region
        access_key_id: your_access_key_id
        secret_access_key: your_secret_access_key
        configuration_set_name: config_set
        topic_arn: arn:aws:sns:region:account-id:your-topic
```

* `region`: the AWS region to connect to
* `access_key_id`: AWS access key id
* `secret_access_key`: AWS secret access key
* `configuration_set_name`: the name of the configuration set to use when sending the email, you don't need to specify the configuration set option if you don't want to handle SES email sending events
* `topic_arn`: the ARN of the SNS topic the configuration set publishes events to. Required by the webhook described in the `Callbacks` section, which rejects messages coming from any other topic

Sincerely uses the `aws-sdk-sesv2` gem to send emails. See [sesv2](https://docs.aws.amazon.com/sdk-for-ruby/v3/api/Aws/SESV2.html) for details.

Furthermore you need to configure Amazon SES to be able to send emails, see [SES](https://docs.aws.amazon.com/ses/latest/dg/Welcome.html) for details.

### Mailjet

```
# config/sincerely.yml
defaults: &defaults
  delivery_methods:
    email:
      delivery_system: Sincerely::DeliverySystems::EmailMailjet
      options:
        api_key: <%= ENV['MAILJET_API_KEY'].to_json %>
        secret_key: <%= ENV['MAILJET_SECRET_KEY'].to_json %>
        webhook_username: <%= ENV['MAILJET_WEBHOOK_USERNAME'].to_json %>
        webhook_password: <%= ENV['MAILJET_WEBHOOK_PASSWORD'].to_json %>
```

* `api_key`, `secret_key`: your Mailjet API key and secret key
* `webhook_username`, `webhook_password`: credentials you choose for the webhook described in the `Callbacks` section, which answers 401 while they are not set
* `api_url`: optional, the API host for accounts outside Mailjet's default region, for example `https://api.us.mailjet.com`. Only HTTPS is accepted, as the requests carry your keys

Sincerely sends through Mailjet's [Send API v3.1](https://dev.mailjet.com/docs/email-api/send-api-v31/send-basic-email) with its own HTTP client, so no extra gem is needed. Templates are rendered by Sincerely, as with SES; Mailjet-hosted templates are not used. Mailjet rejects an email with neither text nor HTML content.

### SMS (Webex Connect)

Add `sms` next to `email`:

```
# config/sincerely.yml
defaults: &defaults
  delivery_methods:
    sms:
      delivery_system: Sincerely::DeliverySystems::SmsImiConnect
      options:
        sandbox: false
        api_version: v2
        api_key: <%= ENV['SMS_GATEWAY_API_KEY'].to_json %>
        sender: <%= ENV['SMS_GATEWAY_SENDER'].to_json %>
```

* `sandbox`: `true` sends through the Webex Connect sandbox, only to verified numbers
* `api_version`: `v1` or `v2`, the default in production. The sandbox only supports `v1`
* `region`: optional, the region of your Webex tenant, for example `uk`
* `api_key`: the service key
* `sender`: the approved sender

See the [sandbox setup](docs/sms.md#webex-connect-sandbox) and the [production configuration, with a Ruby example](docs/sms.md#configuration-and-usage).

## Usage

1. Once the email delivery method is configured you need to create an email template which is used to generate the email content:

```
Sincerely::Templates::EmailLiquidTemplate.create(
  name: 'test',
  subject: 'template for sending messages',
  sender: 'john.doe@gmail.com'
  html_content: 'hi {{name}}',
  text_content: 'hi {{name}}'
)
```

* `name`: unique id of the template
* `subject`: subject of the generated email (can be overwritten in the notification)
* `sender`: email address of the sender
* `html_content`: html content of the generated email, you can use the liquid syntax to use variables in the content, see [liquid](https://github.com/Shopify/liquid) for details
* `text_content`: text content of the generated email, you can use the liquid syntax to use variables in the content, see [liquid](https://github.com/Shopify/liquid) for details

2. You need to create the notification:

```
Notification.create(
  recipient: 'jane.doe@gmail.com',
  notification_type: 'email',
  template: Sincerely::Templates::EmailLiquidTemplate.first,
  delivery_options: {
    template_data: {
      name: 'John Doe'
    },
    subject: 'subject'
  }
)
```
* `recipient`: recipient of the notification
* `notification_type`: email (Amazon SES or Mailjet), sms (Webex Connect / IMI Connect) or push, which requires a custom adapter
* `template`: template to generate the notification content
* `delivery_options`: options for the associated template (`EmailLiquidTemplate` supports (i) the `template_data` option which contains the parameter hash for the liquid template defined in the html_content field of the associated template, (ii) the `subject` option which overwrites the subject defined in the associated template)


3. You need to send the notification:

```
notification.deliver
```

### Inline images

An email notification can carry inline images (for example a logo) in `delivery_options[:attachments]`. Attachments belong to each notification, not to the template, so the image content is stored again in every notification that uses it.

Each attachment is a hash:

* `variable`: the template variable that receives the image's `cid:` URL
* `filename`: the file name of the inline part
* `mime_type`: the image type, for example `image/png`
* `content`: the image data. For a binary file, store it base64-encoded, because the JSON column cannot hold raw bytes
* `encoding`: set to `'base64'` when `content` is base64-encoded, so it is not encoded a second time. Omit it for text content such as an SVG string

The template uses the variable as the image source:

```html
<img src="{{ logo }}">
```

A full example:

```ruby
require 'base64'

template = Sincerely::Templates::EmailLiquidTemplate.create(
  name: 'welcome',
  subject: 'Welcome',
  sender: 'john.doe@gmail.com',
  html_content: '<img src="{{ logo }}"><p>hi {{ name }}</p>',
  text_content: 'hi {{ name }}'
)

notification = Notification.create(
  recipient: 'jane.doe@gmail.com',
  notification_type: 'email',
  template: template,
  delivery_options: {
    template_data: { name: 'Jane Doe' },
    attachments: [
      {
        variable: 'logo',
        filename: 'logo.png',
        mime_type: 'image/png',
        encoding: 'base64',
        content: Base64.strict_encode64(File.binread('logo.png'))
      }
    ]
  }
)

notification.deliver
```

Current limitations:

* Only inline images are supported; downloadable attachments are not.
* The Send page cannot add attachments; they can only be set in code, as above.
* The content is stored again in every notification, and the provider's message size limit applies to the whole email.
* SMS notifications reject attachments.
`deliver` raises when the delivery system cannot send the notification. With Mailjet and SMS the error tells whether it is worth retrying:
* `Sincerely::DeliveryError::Permanent`: it would fail again, for example an invalid address, rejected credentials or an invalid `api_url`. Mailjet may also have accepted the message without returning its id; it is permanent too, so the email is not sent twice. With SMS, it is raised when Webex Connect rejects the message (`SmsImiConnect::Rejected`), when the configuration or the message is invalid, and when the submission could not be confirmed (`SmsImiConnect::Unconfirmed`), network errors and provider outages included, as the SMS may already have been queued
* `Sincerely::DeliveryError::Transient`: it may succeed later, for example a rate limit, a Mailjet outage or a network error. With SMS, only a rate limit (`SmsImiConnect::RateLimited`)

Both expose the provider's HTTP `status`, when there is one. With SES, `deliver` raises the `aws-sdk-sesv2` errors.

Call `deliver` outside database transactions and row locks (`with_lock`): it waits for the provider's API, and a delivery event that reaches the webhook before the transaction commits is ignored, as the notification's `message_id` is not saved yet.

## Notification model
* `recipient`: recipient (email or phone number) of the notification
* `notification_type`: email | sms | push
* `delivery_options`: options for the associated template
* `delivery_system`: associated delivery system
* `delivery_state`: state of the notification
* `template_id`: associated template
* `sent_at`: timestamp of the delivery
* `delivery_attempts`: number of times `deliver` was called for the notification
* `message_id`: message id generated by the delivery system
* `error_message`: why the notification failed, as the delivery system reported it: the rejection reason, the bounce diagnostic (or bounce type), the complaint feedback type (SES) or source (Mailjet), or the SMS submission error, truncated to the column's limit

## Notification states
* `draft`: default state, notification is not yet sent
* `accepted`: the delivery system took the message and will attempt to deliver it to the recipient. With SES, its send event sets it; with Mailjet, which publishes no such event, and with SMS, the successful API call does
* `rejected`: notification is rejected by the delivery system
* `delivered`: notification is successfully delivered by the delivery system
* `bounced`: notification is bounced (ie when an email cannot be delivered to the recipient)
* `opened`: notification is opened
* `clicked`: notification is clicked
* `complained`: notification is complained (ie when the recipient of your email marks your email as spam)

`opened`, `clicked` and `complained` can also follow `accepted` directly: they imply the email was delivered, so the notification moves on even when the delivery event arrives late or is not published.

Apart from `accepted` with Mailjet, and `accepted` and `rejected` with SMS, which are set when the notification is sent, the notification state is updated only if the event callback described in the `Callbacks` section is configured.

## Callbacks

Each email delivery system has a webhook that receives its delivery events. Once in place, it will:
* update the state of the notifications
* create event records for the delivery/bounce/complaint/open/click events

To enable it, run the `events` task described in the `Getting Started` section, then set up your delivery system's webhook.

### Amazon SES

`EmailAwsSes` handles SES email sending events, published through SNS. To enable it make sure:
* you have set the `configuration_set_name` and `topic_arn` options described in the `Configuration` section
* you have run the following task that generates the webhook controller for you
```bash
rails g sincerely:aws_ses_webhook_controller SES_WEBHOOK
```

Furthermore you need to configure Amazon SES to monitor email sending, see [SES email sending events](https://docs.aws.amazon.com/ses/latest/dg/monitor-using-event-publishing.html) for details.

### Mailjet

`EmailMailjet` handles the callbacks of Mailjet's Event API. To enable it:
* set the `webhook_username` and `webhook_password` options described in the `Configuration` section
* run the following task that generates the webhook controller for you
```bash
rails g sincerely:mailjet_webhook_controller MAILJET_WEBHOOK
```
* in your Mailjet account's event notification settings, set the URL with those credentials, for example `https://USERNAME:PASSWORD@your-app.example.com/mailjet_webhook` (URL-encode the password if it has special characters), for the sent, open, click, bounce, blocked and spam events, with event grouping on so they arrive in batches
* turn on open and click tracking in Mailjet, which only sends those events when tracking is on

See [Mailjet webhooks](https://dev.mailjet.com/docs/email-api/webhooks/webhooks-overview) for details. Mailjet's events map to Sincerely's:

| Mailjet | Sincerely event | Notification state |
|---|---|---|
| sent | delivery | delivered |
| open | open | opened |
| click | click | clicked |
| bounce | bounce | bounced |
| blocked | reject | rejected |
| spam | complaint | complained |

Other events, such as unsub, are ignored. The webhook answers 200 for messages Sincerely did not send, as Mailjet's callback covers the whole account. A batch is processed in one transaction: an event that cannot be stored is reported through `Rails.error` and skipped, and any other error rolls the batch back and answers 500, so Mailjet sends it again.

### Customizing the webhook controller

Both webhooks verify the request before processing it, as a `before_action` on `create` and again inside `create`: SES checks the SNS signature and topic (`verify_sns_request`), Mailjet the Basic Auth credentials (`verify_mailjet_request`). If you customize the generated controller:
* if you route the events to another action and override `create` without calling `super`, add that action to the verification after including the concern, for example `before_action :verify_sns_request, only: %i[create your_action]` (redeclaring the callback replaces its `only:` list, so keep `create` in it)
* if the controller uses Rails CSRF protection, exempt that action after including the concern: `skip_before_action :verify_authenticity_token, only: :your_action`. Keep the verification enabled on it; neither SNS nor Mailjet sends a Rails CSRF token.
* callbacks the verification depends on, such as loading the tenant an overridden `delivery_options` reads, must run first: declare them before including the concern, or use `prepend_before_action`

### Event records

Delivery events (delivery/bounce) fields:
* `message_id`: message id generated by the delivery system
* `delivery_system`: associated delivery system
* `event_type`: delivery | bounce
* `recipient`: recipient of the notification
* `delivery_event_type`: bounce type
* `delivery_event_subtype`: bounce subtype
* `options`: other event specific options (if any)
* `timestamp`: timestamp of the event

Engagement events (open/click/complaint) fields:
* `message_id`: message id generated by the delivery system
* `delivery_system`: associated delivery system
* `event_type`: open | click | complaint
* `recipient`: recipient of the notification
* `ip_address`: the recipient's IP address
* `user_agent`: the user agent of the device or email client
* `link`: the URL of the link that the recipient clicked
* `feedback_type`: complaint feedback type
* `options`: other event specific options (if any)
* `timestamp`: timestamp of the event

## Delivery failure event

When a notification becomes `rejected`, `bounced` or `complained`, Sincerely instruments a `delivery_failed.sincerely` event through `ActiveSupport::Notifications`, after the state change is committed. It covers rejections, bounces and complaints received through the delivery system's webhook, and SMS rejected by Webex Connect when they are sent.

The payload holds:
* `notification`: the notification record
* `notification_id`: its id
* `recipient`: its recipient
* `template`: the name of its template
* `state`: `rejected` | `bounced` | `complained`
* `reason`: its `error_message`

Subscribe to it to report failures, for example to your error tracker:
```ruby
ActiveSupport::Notifications.subscribe('delivery_failed.sincerely') do |event|
  Rails.error.report(StandardError.new("Notification #{event.payload[:state]}: #{event.payload[:reason]}"),
                     context: event.payload.except(:notification))
end
```

An error raised by a subscriber does not interrupt the delivery flow: the state change is already committed, so Sincerely reports the error through `Rails.error` and logs it instead of raising it.

The event name is also available as `Sincerely::Mixins::DeliveryFailureEvent::DELIVERY_FAILED_EVENT`.

## Upgrading

### To 2.1.0
* Add the index on `message_id` if your notifications table was created by an earlier version of the generator (see `Getting Started`).
* Give a type to the templates saved without one, or the dashboard's **Templates** page raises `NotImplementedError`. They could not be rendered before, and count as email:
```ruby
class SetNotificationTemplatesType < ActiveRecord::Migration[7.1]
  def up
    execute <<~SQL
      UPDATE notification_templates SET type = 'Sincerely::Templates::EmailLiquidTemplate' WHERE type IS NULL OR type = ''
    SQL
  end

  def down; end
end
```
* If your app has template classes that inherit directly from `Sincerely::Templates::NotificationTemplate`, tell their channel, or the dashboard's **Templates** and **Send** pages raise `NotImplementedError` once one of those templates is saved. Subclasses of `EmailLiquidTemplate` and `SmsLiquidTemplate` inherit it:
```ruby
def self.channel
  'email'
end
```
* `opened`, `clicked` and `complained` can now follow `accepted` directly. If you count or filter notifications by state, expect those transitions.
* If your app calls `deliver` inside a transaction or `with_lock`, move it out (see `Usage`): a delivery event that arrives before the commit is ignored.
* When switching to Mailjet or adding SMS, set its options (see `Configuration`) and handle `Sincerely::DeliveryError::Permanent` and `Sincerely::DeliveryError::Transient` where your app retries or rejects failed deliveries, for example in a delivery job's lists of errors.

### To 2.0.0
* Rails 7.1 or later is required.
* `deliver` now increments `delivery_attempts`. If your app counts attempts itself, stop doing so, or each attempt is counted twice.
* `error_message` now also holds the reason of bounces and complaints, not only of rejections.


## How to Run Tests
You can run unit tests for RubyBlok with the following command:
```
bundle exec rspec
```

## Guide for Contributing
Contributions are made to this repository via Issues and Pull Requests (PRs).
Issues should be used to report bugs, request a new feature, or to discuss potential changes before a PR is created.

## How to Contact Us
For any inquiries, reach out to us at: info@rubyblok.com

## License
RubyBlok is released under the MIT License.