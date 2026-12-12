window.Tour = {
  steps: [],
  index: 0,

  init(steps) {
    this.steps = steps || [];
    let done = false;
    try { done = localStorage.getItem('adminkit_tour_done') === 'true'; } catch (_) {}
    if (!done) {
      Nimbus.render('welcome-nimbus', 'greeting');
      document.getElementById('welcome-screen').classList.remove('hidden');
    } else {
      document.getElementById('main-app').classList.remove('hidden');
    }
  },

  startFromWelcome() {
    document.getElementById('welcome-screen').classList.add('hidden');
    document.getElementById('main-app').classList.remove('hidden');
    this.start();
  },

  start() {
    this.index = 0;
    document.getElementById('tour-box').classList.remove('hidden');
    this.showStep();
  },

  showStep() {
    document.querySelectorAll('.guide-pulse').forEach(el => el.classList.remove('guide-pulse'));
    const step = this.steps[this.index];
    if (!step) { this.finish(); return; }
    document.getElementById('tour-title').textContent = step.title;
    document.getElementById('tour-text').textContent = step.text;
    document.getElementById('tour-back').disabled = this.index === 0;
    document.getElementById('tour-next').textContent = this.index === this.steps.length - 1 ? 'Finish' : 'Next';
    const target = document.querySelector(step.target);
    if (target) target.classList.add('guide-pulse');
  },

  next() {
    if (this.index < this.steps.length - 1) { this.index++; this.showStep(); }
    else { this.finish(); }
  },

  back() {
    if (this.index > 0) { this.index--; this.showStep(); }
  },

  finish() {
    document.querySelectorAll('.guide-pulse').forEach(el => el.classList.remove('guide-pulse'));
    document.getElementById('tour-box').classList.add('hidden');
    try { localStorage.setItem('adminkit_tour_done', 'true'); } catch (_) {}
  }
};
