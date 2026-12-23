# Changelog

All notable changes to this project will be documented in this file.

## [Unreleased]

### Added
- Send Liquid SMS templates through Webex Connect from Ruby or the dashboard. The default adapter uses the IMI Connect v2 endpoint.
- Choose production SMS v1 or v2 with `api_version` and select a Webex tenant with `region`. Existing configurations retain their endpoints.
- Select the Webex Connect v1 sandbox with `sandbox: true` for verified test phones. See the [SMS setup guide](docs/sms.md#webex-connect-sandbox).
- Record gateway acceptance, surface HTTP rejection codes and block automatic resubmission of notifications with an uncertain outcome.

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
