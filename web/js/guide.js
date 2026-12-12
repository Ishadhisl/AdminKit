window.Guide = {
  rules: {},
  enabled: true,
  minimized: false,
  currentTarget: null,
  sound: true,          // read the guide text aloud (English), unless switched off with the Sound button
  lastSpoken: '',       // so the same sentence is not read again every time the page re-checks its state
  voice: null,

  init(rules) {
    this.rules = rules || {};
    try {
      const savedOn = localStorage.getItem('adminkit_guide_on');
      if (savedOn !== null) this.enabled = savedOn === 'true';
      const savedMin = localStorage.getItem('adminkit_guide_min');
      if (savedMin !== null) this.minimized = savedMin === 'true';
      const savedSound = localStorage.getItem('adminkit_guide_sound');
      if (savedSound !== null) this.sound = savedSound === 'true';
    } catch (_) {}
    Nimbus.render('guide-nimbus', 'idle');
    this.pickVoice();
    // Voices load a moment after the page does in some browsers.
    if (this.canSpeak()) window.speechSynthesis.addEventListener('voiceschanged', () => this.pickVoice());
    window.addEventListener('beforeunload', () => this.stopSpeaking());
    this.renderControls();
  },

  // ---- spoken guide (browser text-to-speech; nothing is sent anywhere) --------------------------
  canSpeak() {
    return typeof window !== 'undefined' && 'speechSynthesis' in window && typeof SpeechSynthesisUtterance !== 'undefined';
  },

  pickVoice() {
    if (!this.canSpeak()) return;
    const english = window.speechSynthesis.getVoices().filter(v => /^en([-_]|$)/i.test(v.lang));
    // Prefer the natural-sounding voices the browser or Windows ships with.
    this.voice = english.find(v => /natural|online|google/i.test(v.name) && /^en[-_](US|GB)/i.test(v.lang))
      || english.find(v => /^en[-_]US/i.test(v.lang))
      || english[0] || null;
  },

  speak(text) {
    if (!this.canSpeak() || !this.sound || !this.enabled || this.minimized || !text) return;
    const clean = String(text).replace(/\s+/g, ' ').trim();
    this.stopSpeaking();
    this.lastSpoken = text;
    // Chrome sometimes drops a speak() that comes right after cancel(), so wait a moment first.
    this.timer = setTimeout(() => {
      const synth = window.speechSynthesis;
      const u = new SpeechSynthesisUtterance(clean);
      u.lang = (this.voice && this.voice.lang) || 'en-US';
      if (this.voice) u.voice = this.voice;
      u.rate = 0.95;
      const wrap = document.getElementById('guide-nimbus');
      u.onstart = () => { wrap && wrap.classList.add('nimbus-speaking'); this.setSoundHint(''); };
      u.onend = () => wrap && wrap.classList.remove('nimbus-speaking');
      u.onerror = e => {
        wrap && wrap.classList.remove('nimbus-speaking');
        const why = e && e.error;
        if (!why || why === 'canceled' || why === 'interrupted') return;
        console.warn('Guide speech failed:', why);
        this.setSoundHint(why === 'not-allowed'
          ? 'The browser blocked sound until you click on the page. Click this sentence to hear it.'
          : `The voice could not play (${why}). Check the volume and that this tab is not muted.`);
      };
      if (!synth.getVoices().length) {
        this.setSoundHint('This browser has no voices installed, so the guide cannot talk. In Windows: Settings > Time & language > Speech > Add voices (English), then restart the browser.');
      }
      this.utterance = u;   // keep a reference: Chrome can cut off an utterance that nothing refers to
      if (synth.paused) synth.resume();
      synth.speak(u);
    }, 80);
  },

  // A short line under the sentence that says WHY the guide is silent, so nobody has to open the console.
  setSoundHint(msg) {
    const el = document.getElementById('guide-sound-hint');
    if (!el) return;
    el.textContent = msg || '';
    el.classList.toggle('hidden', !msg);
  },

  stopSpeaking() {
    clearTimeout(this.timer);
    if (this.canSpeak()) window.speechSynthesis.cancel();
    const wrap = document.getElementById('guide-nimbus');
    if (wrap) wrap.classList.remove('nimbus-speaking');
  },

  // Click the sentence in the cloud to hear it again.
  repeat() { this.lastSpoken = ''; this.speak(document.getElementById('guide-text').textContent); },

  toggleSound() {
    this.sound = !this.sound;
    try { localStorage.setItem('adminkit_guide_sound', String(this.sound)); } catch (_) {}
    if (this.sound) this.repeat(); else { this.stopSpeaking(); this.setSoundHint(''); }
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
    const text = customText || rule.text;
    if (textEl) textEl.textContent = text;
    if (text !== this.lastSpoken) this.speak(text);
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
    if (!this.enabled) this.stopSpeaking();
    this.renderControls();
  },

  // Clicking the cloud always brings the guide back, whether it was minimised or switched off.
  wake() {
    if (!this.enabled) { this.enabled = true; try { localStorage.setItem('adminkit_guide_on', 'true'); } catch (_) {} }
    if (this.minimized) { this.minimized = false; try { localStorage.setItem('adminkit_guide_min', 'false'); } catch (_) {} }
    this.renderControls();
    this.repeat();
  },

  toggleMinimize() {
    this.minimized = !this.minimized;
    try { localStorage.setItem('adminkit_guide_min', String(this.minimized)); } catch (_) {}
    if (this.minimized) { this.stopSpeaking(); this.setSoundHint(''); }
    this.renderControls();
  },

  renderControls() {
    const bubble = document.getElementById('guide-bubble');
    const toggleBtn = document.getElementById('btn-guide-toggle');
    const minBtn = document.getElementById('btn-guide-min');
    const soundBtn = document.getElementById('btn-guide-sound');
    if (soundBtn) {
      soundBtn.textContent = `Sound: ${this.sound ? 'On' : 'Off'}`;
      soundBtn.setAttribute('aria-pressed', String(this.sound));
      // Hide the button where the browser has no speech support, instead of offering something that cannot work.
      soundBtn.classList.toggle('hidden', !this.canSpeak());
    }
    if (toggleBtn) toggleBtn.textContent = `Guide: ${this.enabled ? 'On' : 'Off'}`;
    if (bubble) bubble.classList.toggle('hidden', !this.enabled || this.minimized);
    if (minBtn) minBtn.textContent = this.minimized ? 'Show Guide' : 'Minimize';
    if (!this.enabled && this.currentTarget) {
      this.currentTarget.classList.remove('guide-pulse');
      this.currentTarget = null;
    }
  }
};
