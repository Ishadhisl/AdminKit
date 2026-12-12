window.Guide = {
  rules: {},
  enabled: true,
  minimized: false,
  currentTarget: null,

  init(rules) {
    this.rules = rules || {};
    try {
      const savedOn = localStorage.getItem('adminkit_guide_on');
      if (savedOn !== null) this.enabled = savedOn === 'true';
      const savedMin = localStorage.getItem('adminkit_guide_min');
      if (savedMin !== null) this.minimized = savedMin === 'true';
    } catch (_) {}
    Nimbus.render('guide-nimbus', 'idle');
    this.renderControls();
  },

  setState(stateKey, customText) {
    const rule = this.rules[stateKey];
    if (!rule) return;
    if (this.currentTarget) {
      this.currentTarget.classList.remove('guide-pulse');
      this.currentTarget = null;
    }
    const textEl = document.getElementById('guide-text');
    if (textEl) textEl.textContent = customText || rule.text;
    Nimbus.setState('guide-nimbus', rule.nimbus || 'idle');

    if (this.enabled && !this.minimized && rule.target) {
      const targetEl = document.querySelector(rule.target);
      if (targetEl && !targetEl.disabled) {
        targetEl.classList.add('guide-pulse');
        this.currentTarget = targetEl;
      }
    }
  },

  toggleEnabled() {
    this.enabled = !this.enabled;
    try { localStorage.setItem('adminkit_guide_on', String(this.enabled)); } catch (_) {}
    this.renderControls();
  },

  toggleMinimize() {
    this.minimized = !this.minimized;
    try { localStorage.setItem('adminkit_guide_min', String(this.minimized)); } catch (_) {}
    this.renderControls();
  },

  renderControls() {
    const bubble = document.getElementById('guide-bubble');
    const toggleBtn = document.getElementById('btn-guide-toggle');
    const minBtn = document.getElementById('btn-guide-min');
    if (toggleBtn) toggleBtn.textContent = `Guide: ${this.enabled ? 'On' : 'Off'}`;
    if (bubble) bubble.classList.toggle('hidden', !this.enabled || this.minimized);
    if (minBtn) minBtn.textContent = this.minimized ? 'Show Guide' : 'Minimize';
    if (!this.enabled && this.currentTarget) {
      this.currentTarget.classList.remove('guide-pulse');
      this.currentTarget = null;
    }
  }
};
