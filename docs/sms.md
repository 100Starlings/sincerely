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

This example uses production v1 for a UK tenant. Choose the region that hosts your account. Add this block under the appropriate environment in config/sincerely.yml. Merge the sms entry with existing email settings. Use an approved sender and keep the key in the host secret store. Both values enable the UI. Ruby callers can supply a template sender listed in the optional `options.allowed_senders` array.

```yaml
delivery_methods:
  sms:
    delivery_system: Sincerely::DeliverySystems::SmsImiConnect
    options:
      sandbox: false
      api_version: v1
      region: uk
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

## Webex Connect sandbox

The sandbox sends real SMS to [verified phones](https://help.webexconnect.io/docs/sending-and-receiving-sms-using-sandbox). Use a sandbox service key and the assigned **From Number** or sender ID from the Webex sandbox SMS screen. Store these as `SMS_SANDBOX_API_KEY` and `SMS_SANDBOX_SENDER` in the Rails host's local development environment. Keep the key out of source control and chat.

Newly generated configurations select the sandbox in development when either variable is set. Both values are needed for manual sends. Existing hosts should merge this entry into the development section of `config/sincerely.yml`, keeping any email settings.

```yaml
development:
  delivery_methods:
    sms:
      delivery_system: Sincerely::DeliverySystems::SmsImiConnect
      options:
        sandbox: true
        api_key: <%= ENV['SMS_SANDBOX_API_KEY'].to_json %>
        sender: <%= ENV['SMS_SANDBOX_SENDER'].to_json %>
```

Restart Rails. Check that **Send** displays **SMS sandbox** before sending. Choose an SMS template and a single verified number in international format. Confirm that the notification shows `imi_connect_sandbox`, a message ID and accepted status. Verify the text on the handset. If the result is uncertain, check Webex before retrying.

The [sandbox v1 API](https://developers.webexconnect.io/reference/sandbox-post_v1-sms-messages) uses `https://api.us.webexconnect.io/v1/sms/messages`. Sandbox requests put the service key directly in the Authorization header. The adapter always uses the provisioned sender, limits rendered text to 1,024 characters and uses UNICODE for non-ASCII text. It expects HTTP 202 and a messageId. A sandbox error never triggers a production retry. Test production credentials and routing separately.

### Test SMS in the Rails sandbox

Use [sincerely_sandbox](https://github.com/100Starlings/sincerely_sandbox) for integration testing. Clone it alongside this repository so its Gemfile loads `../sincerely`. Follow the sandbox README to set up Rails and add the two sandbox credentials to the application's ignored `.env.local` file. Check the result in Webex or the Rails console because the dashboard history filters by email address.

For offline tests in this gem, run `bundle exec rspec spec/requests/sincerely/sms_spec.rb`. The specs stub Webex requests and require no credentials.

### Authentication and troubleshooting

A live send from the Rails sandbox succeeded using the v1 service key directly in `Authorization`. The automated suite checks both header formats with mocked requests.

| Mode | Endpoint without a region | Authentication header | Credentials |
| --- | --- | --- | --- |
| Sandbox (`true`) | `api.us.webexconnect.io/v1/sms/messages` | `Authorization: <service key>` | `SMS_SANDBOX_API_KEY`, `SMS_SANDBOX_SENDER` |
| Production v1 | `api.imiconnect.io/v1/sms/messages` | `Authorization: <service key>` | `SMS_GATEWAY_API_KEY`, `SMS_GATEWAY_SENDER` |
| Production v2 (default) | `api.imiconnect.io/v2/messages` | `key: <service key>` | `SMS_GATEWAY_API_KEY`, `SMS_GATEWAY_SENDER` |

- If `Sincerely.sms_sandbox?` is true and `Sincerely.sms_enabled?` is false, check that the host loaded both settings. Restart the console or server after editing them.
- For HTTP 403 with Webex code 7001, check the selected service and its current key. Supply the raw key without a Bearer prefix. Older clients using the v2 header in sandbox mode must be updated.
- For code 7004, check the reported parameter, assigned sender and verified international recipient. See the [Webex SMS v1 response examples](https://developers.webexconnect.io/reference/send-sms-api-v1).
- A rejected notification is terminal. Correct the cause before creating a new one. For `sms_submission_unconfirmed`, check Webex logs first to avoid a duplicate.

## Production gateway behavior

With `sandbox: false` or no sandbox option, the adapter uses production credentials. Set `api_version: v1` to use [Send SMS v1](https://developers.webexconnect.io/reference/send-sms-api-v1), or use `v2` for [Send Message v2](https://developers.webexconnect.io/reference/send-sms-message-api-v2). Omitting the version preserves the existing defaults of v2 in production and v1 in sandbox.

The optional SMS `region` selects `api.<region>.webexconnect.io` for either production version. Supported values are `au`, `ca`, `eu`, `in`, `sg`, `uk` and `us`. Check the [Webex tenant endpoints](https://developers.webexconnect.io/reference/know-your-api-endpoints) before selecting one. Omit the region for the legacy `api.imiconnect.io` host. Sandbox mode always uses the US sandbox endpoint and rejects v2 or a non-US region. Unsupported settings raise a delivery error before submission.

Production v1 accepts up to 4,000 rendered characters. It sends a single recipient string and plain content with `contentType` set to `text` or `unicode`. An HTTP 202 response with a message ID indicates acceptance. Production v2 uses the following payload shape.

```json
{"from":"Example","channel":"sms","content":{"type":"text","text":"Hello Sam"},"to":[{"msisdn":["+447700900123"]}]}
```

| Outcome | Persisted record and caller behavior |
| --- | --- |
| v1 HTTP 202 or v2 HTTP success with status queued, both with a nonblank messageId | Persist message_id, delivery_system = imi_connect and sent_at with the set_accepted! transition in one transaction. Clear previous errors. Only a receipt could establish delivered. |
| HTTP 4xx except 408 and 429 | Save a safe error code, transition to rejected, instrument `delivery_failed.sincerely` and raise a typed error. |
| HTTP 429 | Save a safe error code, retain draft and raise a classified error. Let the host decide when to retry a confirmed refusal. |
| Timeout, HTTP 5xx, malformed response, missing ID or uncertain submission | Mark for reconciliation using a safe error code and raise. Block blind retries because the provider may already have queued the SMS. |

Every `deliver` call increments delivery_attempts, including calls that are skipped or blocked before submission.

A row lock protects a claim stored in error_message before submission. A second call skips accepted records. For `sms_submission_unconfirmed`, check the provider log before taking any action. Only clear the marker after confirming the provider never accepted the message. Creating a new record bypasses this protection. The host owns retries, access control and filtering sensitive Rails request parameters such as recipients and template_data.

## Before enabling production

Test the selected production version separately with a service enabled for SMS, an approved sender and a consenting recipient. Confirm the configured endpoint matches the account region. Check costs, limits and log access before sending. Compare the saved message ID with the provider log and verify receipt on the phone. Keep production credentials separate from the sandbox service.
