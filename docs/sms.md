# SMS delivery in Sincerely

Sincerely supports opt-in SMS submission through IMI Connect. A queued response means the provider accepted the request. Handset delivery receipts are outside this release.

## Architecture for a CollectPlus developer

Start with one message. In CollectPlus, `SendVerificationSms` builds the final string, saves a Notification with the mobile number in `recipient` and the body in `options[:message]`, and enqueues its ID. In Sincerely, the host saves a Notification with a template reference and variables. The adapter asks the notification to render the body just before sending. That difference determines where to plug in SMS.

| Responsibility | CollectPlus | Sincerely |
| --- | --- | --- |
| Decide who gets what and when | A service such as `SendVerificationSms` handles business rules and throttling | The host Rails app owns triggers, consent, rate limits and job scheduling |
| Store one send per recipient | `Notification` | A host model, defaulting to Notification, includes [NotificationModel](../lib/sincerely/mixins/notification_model.rb) for validation, JSON options, rendering, delivery and AASM states |
| Select the delivery code | `SendNotificationJob` checks eligibility and selects a service | Calling `notification.deliver` synchronously looks up `delivery_methods[notification_type]` in [configuration](../lib/config/sincerely_config.rb) and calls the configured class with `notification:` and `options:` |
| Compose content | The caller can supply final SMS text | [NotificationTemplate](../lib/sincerely/templates/notification_template.rb) uses the table's type column to load a subclass. That subclass selects [Liquid](../lib/sincerely/renderers/liquid.rb), which interpolates delivery_options.template_data |
| Submit and record | `Notification::SendSmsNotification` calls `ImiApi::SmsGateway`, saves message ID and time, and counts failed attempts | [EmailAwsSes](../lib/sincerely/delivery_systems/email_aws_ses.rb) renders content, submits it and saves provider, message ID and time. SES events arrive separately through the [webhook](../lib/sincerely/mixins/webhooks/aws_ses_events.rb) |

The Rails engine provides a second entry point. With SMS configured, choose **Templates → New SMS Template**, enter a name and text, and preview the saved message. In **Send**, select the SMS template first, then add international phone numbers with a leading + and no internal spaces. [SendController](../app/controllers/sincerely/send_controller.rb) derives the channel from the saved template and delivers synchronously to up to 50 distinct recipients.

## CollectPlus reference

Paths below are relative to the sibling collectplus checkout at `65e7266671`. The code selects IMI Connect. I found no BTI adapter in this path. Confirm the deployed tenant and service with the account owner before live testing.

1. `app/services/send_verification_sms.rb` and `app/jobs/send_notification_job.rb` show creation, throttling and dispatch. Keep Sidekiq and verification logic in the host.
2. `app/services/notification/send_sms_notification.rb` shows the persistence and failure handling.
3. `app/services/imi_api/sms_gateway.rb` defines the wire format. `spec/services/imi_api/sms_gateway_spec.rb` provides payload examples. CollectPlus also supports correlation IDs, event-specific link shortening and click tracking. Defer these and branding switches until a host needs them.

## Configuration and usage

Add this block under the appropriate environment in config/sincerely.yml. Merge the sms entry with existing email settings. Use an approved sender and keep the key in the host secret store. Both values enable the UI. Ruby callers can supply a template sender listed in the optional `options.allowed_senders` array.

```yaml
delivery_methods:
  sms:
    delivery_system: Sincerely::DeliverySystems::SmsImiConnect
    options:
      api_key: <%= ENV['SMS_GATEWAY_API_KEY'].to_json %>
      sender: <%= ENV['SMS_GATEWAY_SENDER'].to_json %>
```

Use a controlled test number. Call deliver after the host transaction commits so the submission marker survives a failure.

```ruby
mobile = ENV.fetch('TEST_SMS_RECIPIENT')
sms_template = Sincerely::Templates::SmsLiquidTemplate.create!(
  name: 'Greeting', text_content: 'Hello {{ name }}'
)
notification = Notification.create!(
  notification_type: 'sms', recipient: mobile, template: sms_template,
  delivery_options: { template_data: { name: 'Sam' } }
)
notification.deliver
```

Existing installations need the standard [notification columns](../lib/generators/templates/notifications_create.rb.erb), including template_id, which older update migrations may omit. Check the text_content column length before saving long templates.

## Gateway behavior

[SmsImiConnect](../lib/sincerely/delivery_systems/sms_imi_connect.rb) renders plain text, validates the sender and number, and submits JSON to `https://api.imiconnect.io/v2/messages` with the API key in the key header. Example payload with fictional values follows.

```json
{"from":"Example","channel":"sms","content":{"type":"text","text":"Hello Sam"},"to":[{"msisdn":["+447700900123"]}]}
```

| Outcome | Persisted record and caller behavior |
| --- | --- |
| HTTP success, status queued and nonblank messageId | Persist message_id, delivery_system = imi_connect and sent_at with the set_accepted! transition in one transaction. Clear previous errors. Only a receipt could establish delivered. |
| HTTP 4xx except 408 and 429 | Increment delivery_attempts, save a safe error code, transition to rejected and raise a typed error. |
| HTTP 429 | Count the failure, retain draft and raise a classified error. Let the host decide when to retry a confirmed refusal. |
| Timeout, HTTP 5xx, malformed response, missing ID or uncertain submission | Mark for reconciliation using a safe error code and raise. Block blind retries because the provider may already have queued the SMS. |

A row lock protects a claim stored in error_message before submission. A second call skips accepted records. For `sms_submission_unconfirmed`, check the provider log before taking any action. Only clear the marker after confirming the provider never accepted the message. Creating a new record bypasses this protection. The host owns retries, access control and filtering sensitive Rails request parameters such as recipients and template_data.

## Test access and rollout

**Offline development needs no account, secrets, AWS access or phone.** Use fake credentials and stub HTTP at the client boundary. Run `bundle exec rspec` from the gem root. Cover Liquid substitutions, blank output, missing config, invalid recipients, channel mismatch, payload and headers, each outcome above, duplicate sends and mixed manual-send results. Exercise template creation, preview and send in a test Rails host. Run existing SES specs with SMS disabled.

**For one live smoke test**, ask the CollectPlus messaging owner for access to an existing non-production IMI service or a dedicated test service. Request an SMS-enabled API key, approved sender, confirmed endpoint and destination permissions. Check whether the service simulates delivery or bills real messages, and arrange a consenting test handset and access to provider logs. CollectPlus uses SMS_GATEWAY_API_KEY in the key header. SMS_GATEWAY_SENDER configures the default sender. No separate account password appears in the send path. Keep credentials in the host secret store.

1. Restrict the test host to the test number and disable retries. Send one harmless unique message using the Ruby example.
2. Match the saved message ID to the provider log and check accepted state and timestamp. If routed to a handset, verify sender and exact rendered text. A simulated queue response proves submission only.
3. Confirm no sensitive data appeared in logs. Disable the SMS configuration and verify email still works. Keep production disabled until the owner confirms sender, costs, limits and handling of uncertain results.
