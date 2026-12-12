window.Nimbus = {
  render(containerId, state = 'idle') {
    const el = document.getElementById(containerId);
    if (!el) return;
    el.innerHTML = `
      <div class="nimbus-wrap nimbus-state-${state}" aria-hidden="true">
        <svg class="nimbus-svg" viewBox="0 0 100 90" xmlns="http://www.w3.org/2000/svg">
          <g class="nimbus-body-group">
            <!-- Fluffy cloud body -->
            <path d="M25,68 C14,68 8,60 8,51 C8,43 14,36 22,35 C24,22 35,14 48,14 C60,14 70,21 73,32 C83,32 92,40 92,50 C92,60 84,68 74,68 Z"
                  fill="#ffffff" stroke="#0f2942" stroke-width="3" stroke-linejoin="round"/>
            <!-- Pink cheeks -->
            <ellipse cx="28" cy="56" rx="6" ry="3.5" fill="#fbcfe8"/>
            <ellipse cx="72" cy="56" rx="6" ry="3.5" fill="#fbcfe8"/>
            <!-- Open eyes -->
            <g class="nimbus-eyes-open">
              <g class="nimbus-pupils">
                <circle cx="37" cy="46" r="5.5" fill="#0f2942"/>
                <circle cx="35.5" cy="44" r="1.8" fill="#ffffff"/>
                <circle cx="63" cy="46" r="5.5" fill="#0f2942"/>
                <circle cx="61.5" cy="44" r="1.8" fill="#ffffff"/>
              </g>
              <rect class="nimbus-eyelid" x="30" y="40" width="14" height="12" fill="#ffffff" style="transform:scaleY(0)"/>
              <rect class="nimbus-eyelid" x="56" y="40" width="14" height="12" fill="#ffffff" style="transform:scaleY(0)"/>
            </g>
            <!-- Happy closed eyes -->
            <g class="nimbus-happy-eyes" stroke="#0f2942" stroke-width="2.8" fill="none" stroke-linecap="round">
              <path d="M32,47 Q37,41 42,47"/>
              <path d="M58,47 Q63,41 68,47"/>
            </g>
            <!-- Mouth -->
            <path class="nimbus-mouth" d="M44,57 Q50,64 56,57 Z" fill="#f43f5e" stroke="#0f2942" stroke-width="2" stroke-linejoin="round"/>
          </g>
          <!-- Working wind swirl -->
          <path class="nimbus-swirl" d="M84,22 A6,6 0 1,1 78,28" fill="none" stroke="#0284c7" stroke-width="2.5" stroke-linecap="round"/>
          <!-- Success sparkles -->
          <g class="nimbus-sparkles" fill="#f59e0b">
            <polygon points="18,16 20,21 25,23 20,25 18,30 16,25 11,23 16,21"/>
            <polygon points="82,12 83.5,16 87.5,17.5 83.5,19 82,23 80.5,19 76.5,17.5 80.5,16"/>
          </g>
          <!-- Oops sweat drop -->
          <path class="nimbus-sweat" d="M80,30 Q84,38 80,41 Q76,38 80,30 Z" fill="#38bdf8" stroke="#0f2942" stroke-width="1.5"/>
        </svg>
      </div>`;
  },
  setState(containerId, state) {
    const el = document.getElementById(containerId);
    if (!el) return;
    const wrap = el.querySelector('.nimbus-wrap');
    if (!wrap) { this.render(containerId, state); return; }
    wrap.className = `nimbus-wrap nimbus-state-${state}`;
  }
};
