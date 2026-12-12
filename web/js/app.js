const SAMPLE_CSV = `Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate
Join,Nimal,Perera,,Sales,Sales Executive,kamal.silva,2026-12-01
Move,,,nimal.perera,Finance,Finance Assistant,sunil.fernando,2026-12-05
Leave,,,nimal.perera,,,,2026-12-10`;

// Everything that comes from the CSV or from the server goes through esc() before it is put into innerHTML.
const esc = v => String(v ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
// PowerShell serialises a one-item array as a bare object, so never trust that a list is really a list.
const asArray = v => (v == null ? [] : Array.isArray(v) ? v : [v]);

const App = {
  strings: {},
  errors: [],
  dryRunCsvHash: null,   // CSV text of the last dry-run that finished with 0 failed rows (unlocks Execute)
  lastDryRun: null,      // { csv, failed } of the most recent dry-run, so we can explain why Execute is locked

  async init() {
    const [en, guide, errors, tour] = await Promise.all([
      fetch('/data/en.json').then(r => r.json()),
      fetch('/data/guide.json').then(r => r.json()),
      fetch('/data/errors.json').then(r => r.json()),
      fetch('/data/tour.json').then(r => r.json())
    ]);
    this.strings = en;
    this.errors = errors;
    this.tourSteps = tour;
    Guide.init(guide);

    // Nothing but the sign-in form is shown until the server confirms we have a session.
    const me = await fetch('/api/me', { credentials: 'same-origin' }).then(r => (r.ok ? r.json() : null)).catch(() => null);
    if (me && me.user) this.startApp(me.user);
    else this.showLogin();
  },

  startApp(user) {
    document.getElementById('signed-in-as').textContent = `Signed in as ${user}`;
    if (this.started) return;
    this.started = true;
    this.showHealthTargets();
    Tour.init(this.tourSteps);
    this.updateCsvState();
  },

  // Name the servers the Health Engine will check, from config\health.json.
  async showHealthTargets() {
    try {
      const cfg = await this.api('/api/config');
      const t = (cfg.Health && cfg.Health.targets) || {};
      const names = [].concat(asArray(t.domainControllers), asArray(t.fileServers), asArray(t.clients)).filter(Boolean);
      if (names.length) {
        document.getElementById('health-help').textContent = `Checks ${names.join(', ')} without changing anything.`;
      }
    } catch (_) { /* keep the generic text */ }
  },

  // All API calls go through here: adds the X-AdminKit header the server requires on POST,
  // and sends you back to the sign-in form if the session has ended.
  async api(path, options = {}) {
    const res = await fetch(path, {
      ...options,
      credentials: 'same-origin',
      headers: { 'Content-Type': 'application/json', 'X-AdminKit': '1', ...(options.headers || {}) }
    });
    let data = {};
    try { data = await res.json(); } catch (_) { /* empty body */ }
    if (res.status === 401 && path !== '/api/login') {
      this.showLogin('Your session ended. Please sign in again.');
      throw new Error('Please sign in again.');
    }
    if (!res.ok || data.error) throw new Error(data.error || `Server error (${res.status})`);
    return data;
  },

  showLogin(message) {
    const err = document.getElementById('login-error');
    err.textContent = message || '';
    err.classList.toggle('hidden', !message);
    document.getElementById('login-screen').classList.remove('hidden');
    document.getElementById('login-user').focus();
  },

  async login(e) {
    e.preventDefault();
    const err = document.getElementById('login-error');
    const btn = document.getElementById('btn-login');
    const pass = document.getElementById('login-pass');
    err.classList.add('hidden');
    btn.disabled = true;
    try {
      const data = await this.api('/api/login', {
        method: 'POST',
        body: JSON.stringify({ username: document.getElementById('login-user').value, password: pass.value })
      });
      document.getElementById('login-screen').classList.add('hidden');
      this.startApp(data.user);
    } catch (ex) {
      err.textContent = ex.message;
      err.classList.remove('hidden');
    } finally {
      pass.value = '';
      btn.disabled = false;
    }
  },

  async logout() {
    try { await this.api('/api/logout', { method: 'POST' }); } catch (_) { /* signing out anyway */ }
    location.reload();
  },

  setExecuteLock(locked, reason = '') {
    const btn = document.getElementById('btn-execute');
    const hint = document.getElementById('execute-hint');
    btn.disabled = locked;
    btn.title = locked ? reason : '';
    hint.textContent = locked ? reason : '';
    hint.classList.toggle('hidden', !locked);
  },

  updateCsvState() {
    const csv = document.getElementById('csv-input').value.trim();
    if (!csv) {
      this.setExecuteLock(true, 'Execute changes is locked: load or paste a CSV first.');
      Guide.setState('people.csvEmpty');
    } else if (this.dryRunCsvHash === csv) {
      this.setExecuteLock(false);
    } else if (this.dryRunCsvHash) {
      this.setExecuteLock(true, 'Execute changes is locked: the CSV changed since the last Dry-run. Run the Dry-run plan again.');
      Guide.setState('people.csvEdited');
    } else if (this.lastDryRun && this.lastDryRun.csv === csv && this.lastDryRun.total === 0) {
      this.setExecuteLock(true, 'Execute changes is locked: no data rows were found in the CSV.');
    } else if (this.lastDryRun && this.lastDryRun.csv === csv && this.lastDryRun.failed > 0) {
      this.setExecuteLock(true, `Execute changes is locked: the last Dry-run had ${this.lastDryRun.failed} failed row(s). Fix them in the CSV, then run the Dry-run plan again.`);
    } else {
      this.setExecuteLock(true, 'Execute changes unlocks after a Dry-run that finishes with 0 failed rows.');
      Guide.setState('people.csvLoaded');
    }
  },

  loadSample() {
    document.getElementById('csv-input').value = SAMPLE_CSV;
    this.dryRunCsvHash = null;
    this.updateCsvState();
  },

  clearCsv() {
    document.getElementById('csv-input').value = '';
    this.dryRunCsvHash = null;
    this.updateCsvState();
  },

  uploadCsv(e) {
    const file = e.target.files[0];
    if (!file) return;
    const reader = new FileReader();
    reader.onload = ev => {
      document.getElementById('csv-input').value = ev.target.result;
      this.dryRunCsvHash = null;
      this.updateCsvState();
    };
    reader.readAsText(file);
  },

  switchTab(name) {
    document.getElementById('tab-people').classList.toggle('active', name === 'people');
    document.getElementById('tab-health').classList.toggle('active', name === 'health');
    document.getElementById('people-tab').classList.toggle('hidden', name !== 'people');
    document.getElementById('health-tab').classList.toggle('hidden', name !== 'health');
    Guide.setState(name === 'people' ? (document.getElementById('csv-input').value.trim() ? 'people.csvLoaded' : 'people.csvEmpty') : 'health.beforeRun');
  },

  mapFriendlyError(raw) {
    const found = this.errors.find(e => raw && raw.includes(e.match));
    return found || { friendly: 'Something went wrong while running this step.', hint: 'Check Technical details below for more information.' };
  },

  async runPeople(execute) {
    const csv = document.getElementById('csv-input').value;
    const errBox = document.getElementById('people-error');
    const resBox = document.getElementById('people-results');
    errBox.classList.add('hidden');
    resBox.innerHTML = '';
    Guide.setState(execute ? 'people.executeWorking' : 'people.dryRunWorking');

    try {
      const data = await this.api('/api/people/run', { method: 'POST', body: JSON.stringify({ csvContent: csv, execute }) });

      const failed = Number(data.Failed) || 0;
      // Older servers can omit TotalRows for a one-row CSV; fall back to succeeded + failed so we never claim "no rows" wrongly.
      const total = Number(data.TotalRows) || ((Number(data.Succeeded) || 0) + (Number(data.Failed) || 0));
      const clean = failed === 0 && total > 0;
      const scheduled = Number(data.Scheduled) || 0;

      if (!execute) {
        this.lastDryRun = { csv: csv.trim(), failed, total };
        this.dryRunCsvHash = clean ? csv.trim() : null;
        this.updateCsvState();
        Guide.setState(clean ? 'people.dryRunOk' : 'people.dryRunFail');
      } else {
        Guide.setState(clean ? 'people.executeOk' : 'people.executeFail',
          clean ? `All done! ${data.Succeeded} row(s) completed${scheduled ? `; ${scheduled} wait for their EffectiveDate` : ''}.` : undefined);
      }

      const items = asArray(data.Actions).map(a =>
        `<li class="plan-item"><span><strong>${esc(a.Action)}</strong> ${esc(a.Target || '')} — ${esc(a.Details || a.Step)}</span><span class="badge badge-${esc(a.Result)}">${esc(a.Result)}</span></li>`
      ).join('');

      let note = '';
      if (total === 0) {
        note = '<div class="alert-note">No data rows were found in the CSV. Execute changes stays locked.</div>';
      } else if (!execute && failed > 0) {
        note = `<div class="alert-note">Execute changes is locked. Fix the ${esc(failed)} failed row(s) below (the row number is the CSV line, header = row 1), then run the Dry-run plan again.</div>`;
      } else if (execute && failed > 0) {
        note = `<div class="alert-note">${esc(failed)} row(s) were NOT applied. Check the failed rows below.</div>`;
      }
      if (scheduled > 0) {
        note += execute
          ? `<div class="alert-note">${esc(scheduled)} row(s) have an EffectiveDate in the future, so nothing was changed for them yet. Run the same CSV again on or after that date.</div>`
          : `<div class="alert-note">${esc(scheduled)} row(s) have an EffectiveDate in the future. Execute will leave them alone until that date.</div>`;
      }

      resBox.innerHTML = `
        <div class="alert ${clean ? 'alert-success' : 'alert-error'}"><strong>${esc(data.Mode)}:</strong> ${esc(data.Succeeded)} succeeded, ${esc(data.Failed)} failed${scheduled ? `, ${esc(scheduled)} scheduled for later` : ''} (Total: ${esc(total)})${note}</div>
        <ul class="plan-list">${items}</ul>
        <details><summary>Technical details</summary><pre>${esc(JSON.stringify(data, null, 2))}</pre></details>`;
    } catch (err) {
      const mapped = this.mapFriendlyError(err.message);
      Guide.setState(execute ? 'people.executeFail' : 'people.dryRunFail');
      errBox.innerHTML = `<strong>${esc(mapped.friendly)}</strong><br/>Hint: ${esc(mapped.hint)}<details><summary>Technical details</summary><pre>${esc(err.message)}</pre></details>`;
      errBox.classList.remove('hidden');
    }
  },

  async runHealth() {
    const errBox = document.getElementById('health-error');
    const resBox = document.getElementById('health-results');
    errBox.classList.add('hidden');
    resBox.innerHTML = '';
    Guide.setState('health.working');

    try {
      const data = await this.api('/api/health/run', { method: 'POST' });

      const byServer = {};
      asArray(data.Results).forEach(r => {
        if (!byServer[r.Server]) byServer[r.Server] = [];
        byServer[r.Server].push(r);
      });

      const cards = Object.keys(byServer).map(srv => {
        const checks = byServer[srv].map(c =>
          `<div class="check-row"><span>${esc(c.Check)}</span><span class="badge badge-${esc(c.Status)}">${esc(c.Status)}: ${esc(c.Value)}</span></div>`
        ).join('');
        const hasUnreachable = byServer[srv].some(c => c.Value === 'unreachable');
        const note = hasUnreachable ? `<p class="help-text" style="margin-top:8px;color:var(--red)">${this.strings.unreachableHint}</p>` : '';
        return `<div class="server-card"><h3>${esc(srv)}</h3>${checks}${note}</div>`;
      }).join('');

      resBox.innerHTML = `
        <div class="health-overall">
          <span class="badge badge-${esc(data.OverallStatus)}">Overall: ${esc(data.OverallStatus)}</span>
          <span>Green = Healthy | Yellow = Warning | Red = Needs Attention</span>
        </div>
        <div class="server-grid">${cards}</div>`;

      Guide.setState(data.OverallStatus === 'Green' ? 'health.afterRunGreen' : 'health.afterRunWarn');
    } catch (err) {
      const mapped = this.mapFriendlyError(err.message);
      errBox.innerHTML = `<strong>${esc(mapped.friendly)}</strong><br/>Hint: ${esc(mapped.hint)}<details><summary>Technical details</summary><pre>${esc(err.message)}</pre></details>`;
      errBox.classList.remove('hidden');
    }
  }
};

window.addEventListener('DOMContentLoaded', () => App.init());
