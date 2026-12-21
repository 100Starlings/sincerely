(function() {
  const MAX_RECIPIENTS = 50;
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
  const sendForm = document.querySelector('.send-form');

  let sms = false;
  let loadingVariables = false;

  function updateChannel() {
    const next = templateSelect.selectedOptions[0]?.dataset.channel === 'sms';
    if (next !== sms) {
      recipients = [];
      recipientInput.value = '';
      renderTags();
      updateCount();
    }
    sms = next;
    recipientInput.placeholder = sms ? 'International number, e.g. +447700900123' : 'Enter email addresses...';
    sendButton.querySelector('.btn-text').textContent = sms ? 'Send SMS' : 'Send Emails';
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
    } else if (count >= 40) {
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

  function parseRecipients(input) {
    const entries = input.split(/[\s,;]+/).filter(e => e.trim());
    entries.forEach(addRecipient);
  }

  // Input handlers
  recipientInput.addEventListener('keydown', (e) => {
    if (e.key === 'Enter' || e.key === ',' || e.key === ' ' || e.key === 'Tab') {
      e.preventDefault();
      const value = recipientInput.value.trim();
      if (value) {
        parseRecipients(value);
        recipientInput.value = '';
      }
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

  recipientInput.addEventListener('blur', () => {
    const value = recipientInput.value.trim();
    if (value) {
      parseRecipients(value);
      recipientInput.value = '';
    }
  });

  tagsContainer.addEventListener('click', () => {
    recipientInput.focus();
  });

  // Template selection
  templateSelect.addEventListener('change', async () => {
    updateChannel();
    variablesGrid.replaceChildren();
    loadingVariables = Boolean(templateSelect.value);
    updateSendButton();

    const templateId = templateSelect.value;
    if (!templateId) {
      templateVariables.style.display = 'none';
      return;
    }

    try {
      const variablesUrl = document.getElementById('templateVariablesUrl').dataset.url.replace(':id', templateId);
      const response = await fetch(variablesUrl);
      const data = await response.json();

      if (templateSelect.value !== templateId) return;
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
        templateVariables.style.display = 'block';
      } else {
        templateVariables.style.display = 'none';
      }
    } catch (err) {
      if (templateSelect.value !== templateId) return;
      alert('Failed to load template variables. Select a template again.');
      templateVariables.style.display = 'none';
    }
  });

  // Send handler
  sendButton.addEventListener('click', async () => {
    const validRecipients = recipients.filter(isValidRecipient);
    if (validRecipients.length === 0) return;

    const templateId = templateSelect.value;
    if (!templateId) return;

    // Collect template data
    const templateData = {};
    variablesGrid.querySelectorAll('input').forEach(input => {
      const name = input.name.match(/template_data\[(\w+)\]/);
      if (name) {
        templateData[name[1]] = input.value;
      }
    });

    // Show loading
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
          template_data: templateData
        })
      });

      const result = await response.json();

      if (!response.ok || !result.success) throw new Error('Submission failed');
      const summary = sms ? 'SMS accepted' : 'emails sent';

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

      if (sms && result.failed > 0) {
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
      alert('Submission failed. Check notification history before retrying.');
    }
  });

  // Reset handler
  resetButton.addEventListener('click', () => {
    recipients = [];
    renderTags();
    updateCount();
    templateSelect.value = '';
    updateChannel();
    templateVariables.style.display = 'none';
    variablesGrid.innerHTML = '';
    sendResult.style.display = 'none';
    renderErrors([], 0);
    sendForm.style.display = 'block';
    sendButton.querySelector('.btn-text').style.display = 'inline';
    sendButton.querySelector('.btn-loader').style.display = 'none';
    updateSendButton();
    recipientInput.focus();
  });

  // Initialize
  updateChannel();
  updateCount();
  updateSendButton();
})();
