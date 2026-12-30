# Changelog

All notable changes to this project will be documented in this file.

## [2.1.0] - 2026-12-19

### Added
- Send Liquid SMS templates through Webex Connect from Ruby or the dashboard. The default adapter uses the IMI Connect v2 endpoint.
- Choose production SMS v1 or v2 with `api_version` and select a Webex tenant with `region`. Existing configurations retain their endpoints.
- Select the Webex Connect v1 sandbox with `sandbox: true` for verified test phones. See the [SMS setup guide](docs/sms.md#webex-connect-sandbox).
- Record gateway acceptance, surface HTTP rejection codes and block automatic resubmission of notifications with an uncertain outcome.
- Mailjet delivery system, `Sincerely::DeliverySystems::EmailMailjet`: sends email through Mailjet's Send API v3.1, with inline images, and moves the notification to `accepted` once Mailjet takes the message, as Mailjet publishes no event for that. Its failures raise `Sincerely::DeliveryError::Permanent` or `Transient`.
- Mailjet webhook, `Sincerely::Mixins::Webhooks::MailjetEvents`: receives Event API callbacks, single or grouped, authenticated with Basic Auth against the new `webhook_username` and `webhook_password` email options, and updates notifications and event records like the SES webhook. It answers 401 when the credentials are not configured.
- `rails g sincerely:mailjet_webhook_controller NAME` generates the Mailjet webhook controller and its route.
- The generated `sincerely.yml` shows the Mailjet configuration, commented out.
- `Sincerely::DeliveryError::Permanent` and `Sincerely::DeliveryError::Transient`, raised by delivery systems so the app can tell a failed delivery that is worth retrying from one that is not. Both expose the provider's HTTP `status`, when there is one. The SMS errors follow it: `RateLimited` is transient; `Rejected`, configuration and validation errors are permanent, and so is `Unconfirmed`, as retrying it could send the SMS twice.
- `Sincerely::DeliverySystems::Base`, the class the SES, Mailjet and SMS delivery systems build on. A custom adapter can subclass it, setting `DELIVERY_SYSTEM` and implementing `send_message`.
- The **Templates** page has **All**, **Email** and **SMS** tabs with their counts, filtering with `?channel=`, and a **Type** column. A single **New Template** menu offers an email or an SMS template.
- The **Send** page has **Email** and **SMS** tabs. The tab chooses the channel: it filters the templates and adapts the recipients field, the notice and the button. The sandbox warning shows only on the **SMS** tab. Each tab keeps its own draft of recipients, template and variable values while the page is open, and a dot marks the tab that holds one.
- `EmailLiquidTemplate` and `SmsLiquidTemplate` tell their channel, `'email'` or `'sms'`, with `.channel` and `#channel`.
- The notification page shows the notification's `error_message`, the reason it failed.
- The send page lists the failed recipients with the reason, when the delivery system raises a `Sincerely::DeliveryError`. Any other error still shows as `Delivery failed`. SMS numbers are masked.

### Changed
- **Breaking**: `NotificationTemplate` can't be saved itself, only its subclasses: a template without a `type` is invalid. Existing ones need a type, or the dashboard's **Templates** page raises (see [Upgrading](README.md#upgrading)).
- **Breaking**: a template class that inherits directly from `NotificationTemplate` must implement `self.channel`, or the dashboard's **Templates** and **Send** pages raise once one of its templates is saved (see [Upgrading](README.md#upgrading)).
- The dashboard's template picker and the **Status**, **Template** and **Type** filters use a styled dropdown that looks the same in every browser. The **Notifications** filter card is titled **Filters**, like the other pages.
- Open, click and complaint events also move a notification out of `accepted`: they imply the email was delivered, and the delivery event may arrive late or not be published at all. A complaint received that way now records its reason and instruments `delivery_failed.sincerely`.
- The SES webhook logs the SNS payload at debug level instead of info, as it holds recipients' email addresses and IPs.
- `Sincerely::Mixins::NotificationModel` and `Sincerely::Mixins::Webhooks::AwsSesEvents` define their methods in the concern instead of its `included` block, so the including model or controller can override them and call `super`.
- The generated notifications migrations index `message_id`, which every delivery event looks the notification up by. Existing installations should add the index themselves (see README).

### Fixed
- The generated `sincerely.yml` includes `topic_arn`, read from `AWS_SNS_TOPIC_ARN`, which the SES webhook has required since 1.2.0, and reads the configuration set from `AWS_SES_CONFIGURATION_SET` instead of a `config_set` placeholder that SES would reject.
- A delivery event without a message id no longer matches a notification that was not sent yet. Events without a type, or of a type Sincerely does not handle, are ignored before the notification is looked up.
- Event values longer than their column, such as a link with tracking parameters or a long user agent, are truncated to the column's limit instead of failing the insert on MySQL.
- The SES webhook answers 403 instead of raising when the email delivery method or its options are not configured, and it can be included in a controller without CSRF protection, such as an `ActionController::API` one.
- `delivery_options_hash` stringifies nested keys, so attachments added to `delivery_options` in place with symbol keys no longer break the delivery.
- Text values in `sincerely.yml` are kept as written. An all-digit credential became a number, one with a comma an array, and `true` or `no` a boolean, so a webhook password like those never matched. Read credentials with `.to_json`, as YAML converts unquoted values too.
- An SES bounce event without `bouncedRecipients` no longer raises: its bounce type and subtype become the reason.
- The notification page shows the **Type** in the same font as the other details.
- The **Status** filter on **Notifications** keeps the chosen status selected after filtering.

## [2.0.0] - 2026-12-18

### Added
- `delivery_failed.sincerely` event, instrumented through `ActiveSupport::Notifications` when a notification becomes `rejected`, `bounced` or `complained`, after the change is committed. Its payload holds the notification, its id, recipient, template name, state and reason. Host apps can subscribe to it to report failed emails. An error raised by a subscriber is reported through `Rails.error` and logged, instead of being raised to the caller (the webhook would answer 500 although the state change was already committed).

### Changed
- **Breaking**: Rails 7.1 or later is required. The gem already relied on `serialize ... coder: JSON`, added in Rails 7.1, so earlier versions were not actually supported.
- **Breaking**: `NotificationModel#deliver` increments `delivery_attempts`. The column has always been part of the generated migration but was never filled. Apps that counted attempts themselves should stop doing so, or each attempt is counted twice.
- `error_message` now also holds the reason of a bounce (its diagnostic code, or its bounce type and subtype) and of a complaint (its feedback type), not only of a rejection. It is saved together with the state change, so the failure event carries it. It is truncated to the column's limit (255 characters on MySQL), as a diagnostic code may be longer, and a blank reason is saved as `nil`.

## [1.2.0] - 2026-09-22

### Security
- The AWS SES webhook now rejects SNS messages whose `TopicArn` is not the configured one, with `403 Forbidden`. Signature verification alone only proves that a message was signed by SNS, not that it came from our topic: any AWS account could subscribe the public endpoint, have the subscription auto-confirmed, and publish SES-shaped events for message ids it knows.

### Added
- `topic_arn` option for the email delivery method, holding the ARN of the SNS topic the SES configuration set publishes to

### Changed
- **Breaking**: the webhook rejects every message when `topic_arn` is not configured. Existing installations must add it to `config/sincerely.yml` before upgrading, or delivery events stop being processed.

## [1.1.4] - 2026-09-21

### Fixed
- Template preview no longer strips the formatting of HTML emails. The preview page's CSP was inherited by the `srcdoc` iframe rendering the email, and `style-src 'self'` blocked the inline `style` attributes emails are built from. Inline styles and `data:` images are now permitted; scripts stay blocked.

## [1.1.3] - 2026-09-17

### Added
- Inline attachments accept an optional `encoding` (e.g. `base64`), passed through to the MIME part's `Content-Transfer-Encoding`. Lets callers embed binary images such as PNGs, whose raw bytes cannot survive the JSON-serialized `delivery_options` column.

## [1.1.2] - 2026-09-17

### Added
- `AwsSesRejectEvent`, carrying the rejection reason reported by SES

## [1.1.1] - 2026-08-28

### Changed
- Email delivery now sends a raw MIME message with images embedded inline (via `cid:`) instead of linking to an externally hosted URL, when attachments are provided. Removes the dependency on a publicly reachable host to render images in emails.

### Added
- `mail` gem dependency, used to build the raw MIME message for inline attachments
- `Notification#render_content` accepts extra template variables, used to inject the generated `cid:` references before rendering

## [1.1.0] - 2026-08-28

### Added
- Mountable notifications dashboard engine: overview stats, delivery/engagement timeline charts, notifications-by-status chart, and configurable time period filters
- Templates CRUD with live preview (tabbed HTML/text preview, sample data input, Liquid variable extraction including filter syntax e.g. `name | upcase`)
- Notifications index and detail views with clickable rows, keyboard navigation, template/notification-type/date-range filters, and pagination
- Delivery and engagement events views with filtering and timelines
- Manual notification sending from the dashboard ("send" feature)
- Dark theme with mobile-friendly nav
- Configurable `return_url`, `return_label`, and `logout_*` options (via YAML or ENV)
- CI workflow to publish the gem to RubyGems automatically on tag push
- arm64-darwin platform support

### Changed
- Dropped the `sincerely.` prefix from view/helper references across dashboard, notifications, templates, delivery/engagement, nav, and send views
- Moved inline JS/CSS/SVGs out of views into the asset pipeline (Sprockets manifest, dedicated JS/CSS files, icon partials) and replaced inline `onclick`/`style` attributes with `data-*` attributes and CSS classes for CSP compatibility
- Extracted controller responsibilities into concerns (pagination, periods, event filtering, delivery metrics/timeline)
- Replaced `pluck`-based `IN` queries with subqueries and added eager loading to avoid N+1 queries; aggregated timeline counts in SQL instead of iterating in Ruby

### Fixed
- Guarded AASM state transitions (`may_*?`) to handle duplicate or out-of-order webhook events
- Corrected timeline bucket boundaries, pagination clamping, invalid date-range handling, and donut chart segment math at 100%
- Returned a 422 (instead of 500) on invalid Liquid template syntax during preview, and generic client errors with full server-side logging on delivery exceptions
- Replaced the logout anchor with `button_to` so it works without Turbo
- Assorted nil/default handling fixes for template subjects, content, and `template_data` across param types

### Security
- Guarded the inline SVG helper against path traversal
- Sandboxed the template preview iframe and added a CSP
- Restricted `template_data` to known Liquid variables instead of permitting arbitrary params

## [1.0.0] - 2024-07-31

### Added
- Initial release
- Amazon SES email sending
- Amazon SES email sending events
- liquid email templates
- notification statuses
