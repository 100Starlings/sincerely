(function() {
  const sendForm = document.querySelector('.send-form');
  const MAX_RECIPIENTS = Number(sendForm.dataset.maxRecipients);
  let recipients = [];

  const tagsContainer = document.getElementById('tagsContainer');
  const tagsList = document.getElementById('tagsList');
  const recipientInput = document.getElementById('recipientInput');
  const recipientsCount = document.getElementById('recipientsCount');
  const templateSelect = document.getElementById('templateSelect');
  const templateVariables = document.getElementById('templateVariables');
  const variablesGrid = document.getElementById('variablesGrid');
  const sendButton = document.getElementById('sendButton');
  const sendOverlay = document.getElementById('sendOverlay');
  const sendResult = document.getElementById('sendResult');
  const resultSuccess = document.getElementById('resultSuccess');
  const resultPartial = document.getElementById('resultPartial');
  const resultMessage = document.getElementById('resultMessage');
  const resultErrors = document.getElementById('resultErrors');
  const resetButton = document.getElementById('resetButton');

  const recipientsHint = document.getElementById('recipientsHint');
  const channelTabs = document.querySelectorAll('.channel-tab');
  const templateOptions = Array.from(templateSelect.options);
  const templatePicker = SincerelyPicker.enhance(templateSelect, {
    leading: document.getElementById('templatePickerIcons')
  });

  const CHANNEL_COPY = JSON.parse(sendForm.dataset.channelCopy);

  let activeChannel = null;
  let sms = false;
  let loadingVariables = false;
  // Bumped by each variables request and by clearing them, so only the latest response is drawn.
  let variablesRequest = 0;
  // The values a restored draft fills in once its fields are drawn.
  let pendingValues = {};
  // What each channel holds while another one is shown, so switching tabs loses nothing.
  // Kept in memory only: recipients are not stored in the browser.
  const drafts = {};

  // A dot on the tabs of the channels that hold a draft, named for screen readers.
  channelTabs.forEach(tab => {
    const dot = document.createElement('span');
    dot.className = 'channel-tab-draft';
    dot.setAttribute('role', 'img');
    dot.setAttribute('aria-label', 'has a draft');
    dot.title = 'Has a draft';
    dot.hidden = true;
    tab.append(dot);
  });

  function renderTemplateOptions(channel) {
    const prompt = new Option(CHANNEL_COPY[channel].prompt, '');
    const options = templateOptions.filter(option => option.dataset.channel === channel);
    prompt.hidden = true;
    templateSelect.replaceChildren(prompt, ...options);
    templateSelect.value = '';
    templateSelect.dataset.pickerEmpty = CHANNEL_COPY[channel].empty;
    templatePicker.refresh();
  }

  function saveDraft() {
    if (!activeChannel) return;
    // Not every browser blurs the input when a tab is clicked, so take what is still typed.
    commitRecipientInput();
    // While the fields are loading, the values are still the ones waiting to fill them.
    const values = loadingVariables ? pendingValues : templateData();
    drafts[activeChannel] = { recipients: [...recipients], templateId: templateSelect.value, values };
  }

  function hasDraft(channel) {
    const draft = drafts[channel];
    return Boolean(draft && (draft.recipients.length || draft.templateId));
  }

  function markDrafts() {
    channelTabs.forEach(tab => {
      const channel = tab.dataset.channel;
      tab.querySelector('.channel-tab-draft').hidden = channel === activeChannel || !hasDraft(channel);
    });
  }

  // Email addresses and phone numbers do not mix, so each channel keeps its own recipients,
  // template and values: the current ones are saved and the new channel's draft is restored.
  function setChannel(channel) {
    if (channel === activeChannel) return;
    saveDraft();
    activeChannel = channel;
    sms = channel === 'sms';
    const draft = drafts[channel] || { recipients: [], templateId: '', values: {} };
    recipients = [...draft.recipients];
    recipientInput.value = '';
    renderTags();
    updateCount();

    channelTabs.forEach(tab => {
      const active = tab.dataset.channel === channel;
      tab.classList.toggle('active', active);
      tab.setAttribute('aria-pressed', active);
    });
    document.querySelectorAll('[data-channel-only]').forEach(element => {
      element.hidden = element.dataset.channelOnly !== channel;
    });

    const copy = CHANNEL_COPY[channel];
    recipientInput.placeholder = copy.placeholder;
    recipientsHint.textContent = copy.hint;
    sendButton.querySelector('.btn-text').textContent = copy.button;

    renderTemplateOptions(channel);
    clearVariables();
    if (draft.templateId) {
      templateSelect.value = draft.templateId;
      templatePicker.sync();
      loadVariables(draft.templateId, draft.values);
    }
    markDrafts();
    updateSendButton();
  }

  // A send and its result belong to one channel, so the switch is locked until Send More.
  function lockChannel(locked) {
    channelTabs.forEach(tab => { tab.disabled = locked; });
  }

  function clearVariables() {
    variablesRequest++;
    loadingVariables = false;
    variablesGrid.replaceChildren();
    templateVariables.style.display = 'none';
  }

  function isValidRecipient(recipient) {
    if (sms) return /^\+[1-9]\d{1,14}$/.test(recipient);
    return /^[^\s@]+@[^\s@]+$/.test(recipient);
  }

  function addRecipient(recipient) {
    recipient = recipient.trim().toLowerCase();
    if (!recipient || recipients.includes(recipient) || recipients.length >= MAX_RECIPIENTS) return false;

    recipients.push(recipient);
    renderTags();
    updateCount();
    updateSendButton();
    return true;
  }

  function removeRecipient(recipient) {
    recipients = recipients.filter(r => r !== recipient);
    renderTags();
    updateCount();
    updateSendButton();
  }

  function renderTags() {
    tagsList.innerHTML = recipients.map(recipient => `
      <span class="tag ${isValidRecipient(recipient) ? '' : 'invalid'}">
        ${escapeHtml(recipient)}
        <button type="button" class="tag-remove" data-recipient="${escapeHtml(recipient)}">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">
            <path d="M18 6L6 18M6 6l12 12"></path>
          </svg>
        </button>
      </span>
    `).join('');

    tagsList.querySelectorAll('.tag-remove').forEach(btn => {
      btn.addEventListener('click', (e) => {
        e.stopPropagation();
        removeRecipient(btn.dataset.recipient);
      });
    });
  }

  function updateCount() {
    const count = recipients.length;
    recipientsCount.textContent = `${count} / ${MAX_RECIPIENTS} recipients`;
    recipientsCount.className = 'recipients-count';
    if (count >= MAX_RECIPIENTS) {
      recipientsCount.classList.add('limit');
    } else if (count >= Math.floor(MAX_RECIPIENTS * 0.8)) {
      recipientsCount.classList.add('warning');
    }
  }

  function updateSendButton() {
    const hasRecipients = recipients.filter(isValidRecipient).length > 0;
    const hasTemplate = templateSelect.value !== '';
    sendButton.disabled = loadingVariables || !hasRecipients || !hasTemplate || (sms && !recipients.every(isValidRecipient));
  }

  function escapeHtml(text) {
    const div = document.createElement('div');
    div.textContent = text;
    return div.innerHTML.replace(/"/g, '&quot;');
  }

  // The server sends only the first errors. Their text can come from the provider, so it is never set as HTML.
  function renderErrors(errors, failed) {
    const lines = errors.map(({ recipient, error }) => {
      const line = document.createElement('li');
      const name = document.createElement('strong');
      name.textContent = recipient;
      line.append(name, `: ${error}`);
      return line;
    });
    if (failed > errors.length) {
      const more = document.createElement('li');
      more.textContent = `and ${failed - errors.length} more`;
      lines.push(more);
    }
    resultErrors.replaceChildren(...lines);
    resultErrors.hidden = lines.length === 0;
  }

  // Turns what is typed in the recipients input into tags.
  function commitRecipientInput() {
    const value = recipientInput.value.trim();
    if (value) {
      parseRecipients(value);
      recipientInput.value = '';
    }
  }

  function parseRecipients(input) {
    const entries = input.split(/[\s,;]+/).filter(e => e.trim());
    entries.forEach(addRecipient);
  }

  // Input handlers
  recipientInput.addEventListener('keydown', (e) => {
    if (e.key === 'Enter' || e.key === ',' || e.key === ' ' || e.key === 'Tab') {
      e.preventDefault();
      commitRecipientInput();
    } else if (e.key === 'Backspace' && !recipientInput.value && recipients.length) {
      removeRecipient(recipients[recipients.length - 1]);
    }
  });

  recipientInput.addEventListener('paste', (e) => {
    e.preventDefault();
    const pastedText = e.clipboardData.getData('text');
    parseRecipients(pastedText);
    recipientInput.value = '';
  });

  recipientInput.addEventListener('blur', commitRecipientInput);

  tagsContainer.addEventListener('click', () => {
    recipientInput.focus();
  });

  // Channel tabs
  channelTabs.forEach(tab => {
    tab.addEventListener('click', () => setChannel(tab.dataset.channel));
  });

  // The values typed in the variable fields, by variable name.
  function templateData() {
    const data = {};
    variablesGrid.querySelectorAll('input').forEach(input => {
      const name = input.name.match(/template_data\[(\w+)\]/);
      if (name) data[name[1]] = input.value;
    });
    return data;
  }

  // Draws the template's variable fields, filled with values when a draft is restored.
  async function loadVariables(templateId, values = {}) {
    const request = ++variablesRequest;
    pendingValues = values;
    variablesGrid.replaceChildren();
    loadingVariables = Boolean(templateId);
    updateSendButton();

    if (!templateId) {
      templateVariables.style.display = 'none';
      return;
    }

    try {
      const variablesUrl = document.getElementById('templateVariablesUrl').dataset.url.replace(':id', templateId);
      const response = await fetch(variablesUrl);
      const data = await response.json();

      if (request !== variablesRequest) return;
      if (!response.ok) throw new Error('Unable to load variables');
      loadingVariables = false;
      updateSendButton();
      if (data.variables && data.variables.length > 0) {
        variablesGrid.innerHTML = data.variables.map(v => {
          const label = v.replace(/_/g, ' ').replace(/\b\w/g, c => c.toUpperCase());
          return `
            <div class="variable-field">
              <label for="var_${v}">${label}</label>
              <input type="text" id="var_${v}" name="template_data[${v}]" placeholder="${label}...">
            </div>
          `;
        }).join('');
        // Set as properties, not in the HTML, so the values need no escaping.
        data.variables.forEach(v => {
          const input = document.getElementById(`var_${v}`);
          if (input && Object.hasOwn(values, v)) input.value = values[v];
        });
        templateVariables.style.display = 'block';
      } else {
        templateVariables.style.display = 'none';
      }
    } catch (err) {
      if (request !== variablesRequest) return;
      // Back to the placeholder, so picking the same template again is a change and retries.
      templateSelect.value = '';
      templatePicker.sync();
      loadingVariables = false;
      updateSendButton();
      templateVariables.style.display = 'none';
      alert('Failed to load template variables. Select a template again.');
    }
  }

  // Template selection
  templateSelect.addEventListener('change', () => loadVariables(templateSelect.value));

  // Send handler
  sendButton.addEventListener('click', async () => {
    const validRecipients = recipients.filter(isValidRecipient);
    if (validRecipients.length === 0) return;

    const templateId = templateSelect.value;
    if (!templateId) return;

    // The result describes the channel the send started on.
    const sentSms = sms;

    // Show loading
    lockChannel(true);
    sendOverlay.classList.add('active');
    sendButton.querySelector('.btn-text').style.display = 'none';
    sendButton.querySelector('.btn-loader').style.display = 'inline-flex';
    sendButton.disabled = true;

    try {
      const createUrl = document.getElementById('sendCreateUrl').dataset.url;
      const response = await fetch(createUrl, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'X-CSRF-Token': document.querySelector('meta[name="csrf-token"]').content
        },
        body: JSON.stringify({
          recipients: validRecipients.join(','),
          template_id: templateId,
          template_data: templateData()
        })
      });

      const result = await response.json();

      if (!response.ok || !result.success) throw new Error('Submission failed');
      const summary = sentSms ? 'SMS accepted' : 'emails sent';

      // Hide loading, show result
      sendOverlay.classList.remove('active');
      sendForm.style.display = 'none';

      if (result.failed > 0) {
        resultSuccess.style.display = 'none';
        resultPartial.style.display = 'flex';
        resultMessage.innerHTML = `<strong>${result.sent}</strong> ${summary}, <span class="failed">${result.failed}</span> failed`;
      } else {
        resultSuccess.style.display = 'flex';
        resultPartial.style.display = 'none';
        resultMessage.innerHTML = `<strong>${result.sent}</strong> ${summary} successfully!`;
      }

      if (sentSms && result.failed > 0) {
        resultMessage.append('. Check notification history before retrying.');
      }
      renderErrors(result.errors, result.failed);
      sendResult.style.display = 'flex';
    } catch (err) {
      console.error('Send failed:', err);
      sendOverlay.classList.remove('active');
      sendButton.querySelector('.btn-text').style.display = 'inline';
      sendButton.querySelector('.btn-loader').style.display = 'none';
      sendButton.disabled = false;
      lockChannel(false);
      alert('Submission failed. Check notification history before retrying.');
    }
  });

  // Reset handler
  resetButton.addEventListener('click', () => {
    recipients = [];
    renderTags();
    updateCount();
    templateSelect.value = '';
    templatePicker.sync();
    clearVariables();
    sendResult.style.display = 'none';
    renderErrors([], 0);
    sendForm.style.display = 'block';
    sendButton.querySelector('.btn-text').style.display = 'inline';
    sendButton.querySelector('.btn-loader').style.display = 'none';
    lockChannel(false);
    updateSendButton();
    recipientInput.focus();
  });

  // Initialize
  setChannel('email');
})();
