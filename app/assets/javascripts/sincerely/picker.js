// Draws a native <select> as a styled dropdown that looks the same in every browser.
// The select stays in the page, hidden, so it keeps the value, submits with its form and fires `change`.
// Options with the `hidden` attribute are left out of the menu: use one as a placeholder.
// Mark a select with data-picker to enhance it on load; data-picker-class adds classes to the trigger.
window.SincerelyPicker = (function() {
  const pickers = new WeakMap();
  let openPicker = null;
  let count = 0;

  function enhance(select, { leading } = {}) {
    if (pickers.has(select)) return pickers.get(select);

    const triggerId = `${select.id || `select${++count}`}Picker`;
    const menuId = `${triggerId}Menu`;

    const wrapper = document.createElement('div');
    wrapper.className = 'picker';

    const trigger = document.createElement('button');
    trigger.type = 'button';
    trigger.id = triggerId;
    trigger.className = `picker-trigger ${select.dataset.pickerClass || ''}`.trim();
    trigger.setAttribute('aria-haspopup', 'listbox');
    trigger.setAttribute('aria-expanded', 'false');
    trigger.setAttribute('aria-controls', menuId);

    const label = document.createElement('span');
    label.className = 'picker-label';

    const chevron = document.createElement('span');
    chevron.className = 'picker-chevron';
    const chevronIcon = document.getElementById('pickerChevron');
    if (chevronIcon) chevron.append(chevronIcon.content.cloneNode(true));

    if (leading) trigger.append(leading);
    trigger.append(label, chevron);

    const menu = document.createElement('ul');
    menu.className = 'picker-menu floating-menu';
    menu.id = menuId;
    menu.setAttribute('role', 'listbox');
    menu.hidden = true;

    select.parentNode.insertBefore(wrapper, select);
    wrapper.append(trigger, menu, select);
    select.hidden = true;

    const labels = select.id ? Array.from(document.querySelectorAll(`label[for="${select.id}"]`)) : [];
    // A label would replace the trigger's text as its accessible name, hiding the selected value:
    // name it after the field labels and the value. The labels still point at it, so a click opens it.
    label.id = `${triggerId}Value`;
    labels.forEach((l, index) => {
      l.htmlFor = triggerId;
      if (!l.id) l.id = `${triggerId}Label${index}`;
    });
    if (labels.length) {
      const fieldLabelIds = labels.map(l => l.id).join(' ');
      trigger.setAttribute('aria-labelledby', `${fieldLabelIds} ${label.id}`);
      menu.setAttribute('aria-labelledby', fieldLabelIds);
    }

    function items() {
      return Array.from(menu.querySelectorAll('.picker-option'));
    }

    function sync() {
      const selected = select.selectedOptions[0];
      label.textContent = selected ? selected.textContent.trim() : '';
      label.classList.toggle('placeholder', !selected || selected.hidden);
      items().forEach(item => item.setAttribute('aria-selected', item.dataset.value === select.value));
    }

    function refresh() {
      const options = Array.from(select.options).filter(option => !option.hidden);
      const nodes = options.map(option => {
        const item = document.createElement('li');
        item.className = 'picker-option';
        item.setAttribute('role', 'option');
        item.tabIndex = -1;
        item.dataset.value = option.value;
        item.textContent = option.textContent.trim();
        return item;
      });
      if (nodes.length === 0) {
        const empty = document.createElement('li');
        empty.className = 'picker-empty';
        empty.textContent = select.dataset.pickerEmpty || 'No options';
        nodes.push(empty);
      }
      menu.replaceChildren(...nodes);
      sync();
    }

    function open() {
      if (openPicker && openPicker !== api) openPicker.close();
      menu.hidden = false;
      trigger.setAttribute('aria-expanded', 'true');
      openPicker = api;
      const list = items();
      (list.find(item => item.dataset.value === select.value) || list[0])?.focus();
    }

    function close({ focusTrigger = false } = {}) {
      if (menu.hidden) return;
      menu.hidden = true;
      trigger.setAttribute('aria-expanded', 'false');
      if (openPicker === api) openPicker = null;
      if (focusTrigger) trigger.focus();
    }

    function pick(value) {
      close({ focusTrigger: true });
      if (select.value === value) return;
      select.value = value;
      sync();
      select.dispatchEvent(new Event('change', { bubbles: true }));
    }

    trigger.addEventListener('click', () => (menu.hidden ? open() : close()));

    trigger.addEventListener('keydown', (e) => {
      if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
        e.preventDefault();
        open();
      } else if (e.key === 'Escape' || e.key === 'Tab') {
        close();
      }
    });

    menu.addEventListener('click', (e) => {
      const item = e.target.closest('.picker-option');
      if (item) pick(item.dataset.value);
    });

    menu.addEventListener('keydown', (e) => {
      const list = items();
      const index = list.indexOf(document.activeElement);
      if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
        e.preventDefault();
        const step = e.key === 'ArrowDown' ? 1 : -1;
        list[Math.min(Math.max(index + step, 0), list.length - 1)]?.focus();
      } else if ((e.key === 'Enter' || e.key === ' ') && index >= 0) {
        e.preventDefault();
        pick(list[index].dataset.value);
      } else if (e.key === 'Escape' || e.key === 'Tab') {
        // On Tab the focus goes back to the trigger first, so the browser moves on from there.
        close({ focusTrigger: true });
      }
    });

    // A click on a label reaches the trigger as a click too, which toggles the menu.
    const owns = target => wrapper.contains(target) || labels.some(l => l.contains(target));
    const api = { refresh, sync, close, owns };
    pickers.set(select, api);
    refresh();
    return api;
  }

  document.addEventListener('click', (e) => {
    if (openPicker && !openPicker.owns(e.target)) openPicker.close();
  });

  document.addEventListener('DOMContentLoaded', () => {
    document.querySelectorAll('select[data-picker]').forEach(select => enhance(select));
  });

  // Going back restores the selects' values without a change event.
  window.addEventListener('pageshow', () => {
    document.querySelectorAll('select').forEach(select => pickers.get(select)?.sync());
  });

  return { enhance };
})();
