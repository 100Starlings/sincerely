# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'NotificationModel' do
  describe 'validations' do
    subject(:model) { Notification.new(**attributes) }

    context 'with proper attributes' do
      let(:attributes) { { recipient: 'recipient', notification_type: 'email' } }

      it 'is valid' do
        expect(model.valid?).to be true
      end
    end

    context 'with missing recipient' do
      let(:attributes) { {} }

      it 'is invalid' do
        expect(model.valid?).to be false
      end

      it 'shows error message' do
        model.valid?
        expect(model.errors.full_messages).to include("Recipient can't be blank")
      end
    end

    context 'with inproper notification_type' do
      let(:attributes) { { notification_type: 'test' } }

      it 'is invalid' do
        expect(model.valid?).to be false
      end

      it 'shows error message' do
        model.valid?
        expect(model.errors.full_messages).to include('Notification type is not included in the list')
      end
    end
  end

  describe 'delivery state' do
    let(:model) do
      Notification.create(recipient: 'recipient', notification_type: 'email')
    end

    it 'is draft by default' do
      expect(model.draft?).to be true
    end

    it 'changes state on events' do
      model.set_delivered!
      expect(model.reload.delivered?).to be true
    end

    context 'when engagement arrives before the delivery event' do
      before { model.set_accepted! }

      { set_opened: 'opened', set_clicked: 'clicked', set_complained: 'complained' }.each do |event_name, state|
        it "moves from accepted to #{state}" do
          model.public_send(:"#{event_name}!")

          expect(model.reload.delivery_state).to eq(state)
        end
      end
    end
  end

  describe 'delivery failure event' do
    let(:template) { Sincerely::Templates::EmailLiquidTemplate.create!(name: 'welcome', sender: 'from@doe.com') }
    let(:model) do
      Notification.create!(recipient: 'john@doe.com', notification_type: 'email', template:,
                           delivery_state: 'accepted')
    end
    let(:payloads) { [] }

    around do |example|
      subscriber = ActiveSupport::Notifications.subscribe('delivery_failed.sincerely') do |*, payload|
        payloads << payload
      end
      example.run
    ensure
      ActiveSupport::Notifications.unsubscribe(subscriber)
    end

    %i[set_rejected set_bounced].each do |event_name|
      it "is instrumented on #{event_name}" do
        model.error_message = 'mailbox does not exist'
        model.public_send(:"#{event_name}!")

        expect(payloads).to contain_exactly(notification: model, notification_id: model.id, recipient: 'john@doe.com',
                                            template: 'welcome', state: model.delivery_state,
                                            reason: 'mailbox does not exist')
      end
    end

    it 'is instrumented on set_complained' do
      model.set_delivered!
      model.set_complained!

      expect(payloads).to contain_exactly(a_hash_including(state: 'complained'))
    end

    it 'is not instrumented on other states' do
      model.set_delivered!

      expect(payloads).to be_empty
    end

    context 'when a subscriber raises' do
      let(:error) { RuntimeError.new('subscriber bug') }
      let!(:failing_subscriber) do
        ActiveSupport::Notifications.subscribe('delivery_failed.sincerely') { raise error }
      end

      before { allow(Rails.error).to receive(:report) }
      after { ActiveSupport::Notifications.unsubscribe(failing_subscriber) }

      it 'reports the error without raising it, keeping the state change' do
        expect { model.set_rejected! }.not_to raise_error

        expect(model.reload).to be_rejected
        expect(Rails.error).to have_received(:report)
          .with(error, context: { notification_id: model.id }, source: 'delivery_failed.sincerely')
      end
    end

    it 'is instrumented once, with the final reason, when saved again in the same transaction' do
      Notification.transaction do
        model.set_rejected!
        model.update!(error_message: 'final reason')
      end

      expect(payloads).to contain_exactly(a_hash_including(state: 'rejected', reason: 'final reason'))
    end

    it 'is not instrumented when the transaction is rolled back' do
      Notification.transaction do
        model.set_rejected!
        raise ActiveRecord::Rollback
      end

      expect(payloads).to be_empty
    end

    it 'is not instrumented when the notification is destroyed in the same transaction' do
      Notification.transaction do
        model.set_rejected!
        model.destroy!
      end

      expect(payloads).to be_empty
    end

    it 'is not instrumented when the state leaves failure in the same transaction' do
      Notification.transaction do
        model.set_rejected!
        model.update!(delivery_state: 'delivered')
      end

      expect(payloads).to be_empty
    end

    it 'is not instrumented again when a failed notification is saved' do
      model.set_rejected!
      model.update!(error_message: 'later note')

      expect(payloads.size).to eq(1)
    end
  end

  describe 'delivery failure event without subscribers' do
    it 'does not load the template' do
      template = Sincerely::Templates::EmailLiquidTemplate.create!(name: 'welcome', sender: 'from@doe.com')
      Notification.create!(recipient: 'john@doe.com', notification_type: 'email', template:)
      model = Notification.last

      model.set_rejected!

      expect(model.association(:template)).not_to be_loaded
    end
  end

  describe '#error_message' do
    it 'is truncated to the column limit' do
      model = Notification.new(error_message: 'x' * 300)

      expect(model.error_message.length).to eq(255)
    end

    it 'keeps nil' do
      expect(Notification.new(error_message: nil).error_message).to be_nil
    end

    it 'turns a blank message into nil' do
      expect(Notification.new(error_message: ' ').error_message).to be_nil
    end

    it 'turns a blank message longer than the column into nil' do
      expect(Notification.new(error_message: ' ' * 300).error_message).to be_nil
    end

    context 'when the column has no limit' do
      before do
        column = Notification.columns_hash['error_message'].dup
        allow(column).to receive(:limit).and_return(nil)
        allow(Notification).to receive(:columns_hash).and_wrap_original do |original|
          original.call.merge('error_message' => column)
        end
      end

      it 'keeps the whole message' do
        expect(Notification.new(error_message: 'x' * 300).error_message.length).to eq(300)
      end
    end
  end

  describe '#delivery_options_hash' do
    it 'stringifies nested keys of options changed in place' do
      model = Notification.new(delivery_options: {})
      model.delivery_options[:attachments] = [{ variable: 'logo', filename: 'logo.png' }]

      expect(model.delivery_options_hash).to eq('attachments' => [{ 'variable' => 'logo', 'filename' => 'logo.png' }])
    end

    it 'is an empty hash without delivery options' do
      expect(Notification.new.delivery_options_hash).to eq({})
    end
  end

  describe 'overriding in the including model' do
    # Named before the mixin is included, as AASM needs the class name.
    let(:model_class) do
      stub_const('OverridingNotification', Class.new(ActiveRecord::Base)).class_eval do # rubocop:disable Rails/ApplicationRecord
        self.table_name = 'notifications'
        include Sincerely::Mixins::NotificationModel

        def delivery_options_hash
          super.merge('source' => 'app')
        end

        self
      end
    end

    it 'lets the model call super from its own methods' do
      model = model_class.new(delivery_options: { subject: 'Hi' })

      expect(model.delivery_options_hash).to eq('subject' => 'Hi', 'source' => 'app')
    end
  end

  describe '#render_subject' do
    let(:template) { Sincerely::Templates::EmailLiquidTemplate.create(name: 'welcome', subject: 'Welcome {{ name }}') }

    def notification_with(delivery_options)
      Notification.new(recipient: 'recipient', notification_type: 'email', template:, delivery_options:)
    end

    it "renders the template's subject with the template data" do
      expect(notification_with(template_data: { name: 'Jane' }).render_subject).to eq('Welcome Jane')
    end

    it "prefers the delivery options' subject" do
      notification = notification_with(subject: 'Hi {{ name }}', template_data: { name: 'Jane' })

      expect(notification.render_subject).to eq('Hi Jane')
    end

    it 'is empty without any subject' do
      template.update!(subject: nil)

      expect(notification_with({}).render_subject).to eq('')
    end
  end

  describe '#render_content' do
    subject(:render_content) { model.render_content(content_type) }

    let(:attributes) { { name: 'template', html_content: 'html', text_content: 'text' } }
    let(:template) { Sincerely::Templates::EmailLiquidTemplate.create(**attributes) }

    let(:model) do
      Notification
        .create(recipient: 'recipient', notification_type: 'email', template:)
    end

    context 'when rendering html content' do
      let(:content_type) { :html }

      it 'returns rendered html content' do
        expect(render_content).to eq('html')
      end
    end

    context 'when rendering text content' do
      let(:content_type) { :text }

      it 'returns rendered text content' do
        expect(render_content).to eq('text')
      end
    end

    context 'when extra template data is provided' do
      subject(:render_content) { model.render_content(:html, 'icon_url' => 'cid:123') }

      let(:attributes) { { name: 'template', html_content: 'Hi {{ name }}, see {{ icon_url }}' } }
      let(:model) do
        Notification.create(recipient: 'recipient', notification_type: 'email', template:,
                            delivery_options: { template_data: { name: 'Daniel' } })
      end

      it 'merges the extra data in without dropping the existing template data' do
        expect(render_content).to eq('Hi Daniel, see cid:123')
      end
    end
  end

  describe 'deliver' do
    let(:model) { Notification.create(recipient: 'john@doe.com', notification_type: 'email') }

    context 'when there is no delivery method configured' do
      it 'raises an error' do
        expect { model.deliver }.to(raise_error(StandardError, 'Delivery method not configured for email.'))
      end
    end

    context 'when there is a delivery method configured' do
      let(:delivery_method_options) do
        { region: 'region', access_key_id: 'access_key_id', secret_access_key: 'secret_access_key' }
      end

      let(:configured_delivery_methods) do
        instance_double(
          Sincerely::SincerelyConfig,
          delivery_methods: {
            'email' => {
              'delivery_system' => 'Sincerely::DeliverySystems::EmailAwsSes',
              'options' => delivery_method_options
            }
          }
        )
      end

      before do
        allow(Sincerely).to(receive(:config).and_return(configured_delivery_methods))
        allow(Sincerely::DeliverySystems::EmailAwsSes).to(receive(:call))
      end

      it 'calls the delivery method call' do
        model.deliver

        expect(Sincerely::DeliverySystems::EmailAwsSes)
          .to(have_received(:call).with(notification: model, options: delivery_method_options))
      end

      it 'counts each delivery attempt' do
        2.times { model.deliver }

        expect(model.reload.delivery_attempts).to eq(2)
      end
    end
  end
end
