# Sincerely
[SMS setup and architecture guide](docs/sms.md)

## Introduction
Sincerely is a Rails engine for sending email through AWS SES and SMS through IMI Connect.

## Table of Contents
1. [Installation](#installation)
2. [Getting Started](#getting-started)
3. [Configuration](#configuration)
4. [Usage](#usage)
5. [Notification model](#notification-model)
6. [Notification states](#notification-states)
7. [Callbacks](#callbacks)
8. [Delivery failure event](#delivery-failure-event)
9. [How to Run Tests](#how-to-run-tests)
10. [Guide for Contributing](#guide-for-contributing)
11. [How to Contact Us](#how-to-contact-us)
12. [License](#license)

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

2. Configure the channels you use in `config/sincerely.yml`. For SMS, follow the [sandbox setup](docs/sms.md#webex-connect-sandbox) or the [production v1 or v2 configuration and Ruby example](docs/sms.md#configuration-and-usage).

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
    sms:
      delivery_system: Sincerely::DeliverySystems::SmsImiConnect
      options:
        sandbox: false
        api_version: v2
        api_key: <%= ENV['SMS_GATEWAY_API_KEY'].to_json %>
        sender: <%= ENV['SMS_GATEWAY_SENDER'].to_json %>
```

* `region`: the AWS region to connect to
* `access_key_id`: AWS access key id
* `secret_access_key`: AWS secret access key
* `configuration_set_name`: the name of the configuration set to use when sending the email, you don't need to specify the configuration set option if you don't want to handle SES email sending events
* `topic_arn`: the ARN of the SNS topic the configuration set publishes events to. Required by the webhook described in the `Callbacks` section, which rejects messages coming from any other topic

Sincerely uses the `aws-sdk-sesv2` gem to send emails. See [sesv2](https://docs.aws.amazon.com/sdk-for-ruby/v3/api/Aws/SESV2.html) for details.

Furthermore you need to configure Amazon SES to be able to send emails, see [SES](https://docs.aws.amazon.com/ses/latest/dg/Welcome.html) for details.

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
* `notification_type`: email or sms. Push requires a custom adapter.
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
* `error_message`: why the notification failed: the rejection reason, the bounce diagnostic code (or bounce type), the complaint feedback type or the SMS submission error, truncated to the column's limit

## Notification states
* `draft`: default state, notification is not yet sent
* `accepted`: the send request was successful and the delivery system will attempt to deliver the message to the recipient’s mail server
* `rejected`: notification is rejected by the delivery system
* `delivered`: notification is successfully delivered by the delivery system
* `bounced`: notification is bounced (ie when an email cannot be delivered to the recipient)
* `opened`: notification is opened
* `clicked`: notification is clicked
* `complained`: notification is complained (ie when the recipient of your email marks your email as spam)

`opened`, `clicked` and `complained` can also follow `accepted` directly: they imply the email was delivered, so the notification moves on even when the delivery event arrives late or is not published.

SMS notifications become `accepted` or `rejected` when they are sent. Other state changes require the event callback to be configured.

## Callbacks

`EmailAwsSes` delivery system handles SES email sending events. To enable it make sure:
* you have run the `events` task described in the `Getting Started` section
* you have set the `configuration_set_name` and `topic_arn` options described in the `Configuration` section
* you have run the following task that generates the webhook controller for you
```bash
rails g sincerely:aws_ses_webhook_controller SES_WEBHOOK
```

Furthermore you need to configure Amazon SES to monitor email sending, see [SES email sending events](https://docs.aws.amazon.com/ses/latest/dg/monitor-using-event-publishing.html) for details.

Once the webhook controller is in place, it will:
* update the state of the notifications
* create event records for the bounce/complaint/open/click events

The webhook checks the SNS signature and topic before processing a message, as a `before_action` on `create` and again inside `create`. If you customize the generated controller:
* if you route SNS to another action and override `create` without calling `super`, add that action to verification after including the concern: `before_action :verify_sns_request, only: %i[create your_action]` (redeclaring the callback replaces its `only:` list, so keep `create` in it)
* if the controller uses Rails CSRF protection, exempt the alternate SNS action after including the concern: `skip_before_action :verify_authenticity_token, only: :your_action`. Keep SNS verification enabled on that action; SNS does not send a Rails CSRF token.
* callbacks the verification depends on, such as loading the tenant an overridden `delivery_options` reads, must run first: declare them before including the concern, or use `prepend_before_action`

Delivery events (delivery/bounce) fields:
* `message_id`: message id generated by the delivery system
* `delivery_system`: associated delivery system
* `event_type`: delivery | bounce
* `recipient`: recipient of the notification
* `delivery_event_type`: bounce type
* `delivery_event_subtype`: bounce subtype
* `options`: other event specific options (if any)
* `timestamp`: timestamp of the event

Engagement events (open/click/compaint) fields:
* `message_id`: message id generated by the delivery system
* `delivery_system`: associated delivery system
* `event_type`: open | click | compaint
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