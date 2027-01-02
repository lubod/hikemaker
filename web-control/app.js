(() => {
  'use strict';

  const PREFS_KEY = 'ahoypeaks_ctl_prefs';
  const POLL_INTERVAL_MS = 4000;
  const API_BASE =
    window.location.port === '8087'
      ? ''
      : window.location.protocol === 'https:'
      ? '/hikemaker/ctl' // behind the login gateway, which still knows the old name
      : `${window.location.protocol}//${window.location.hostname}:8087`;

  const statusBadge = document.getElementById('statusBadge');
  const metricProcs = document.getElementById('metricProcs');
  const metricUptime = document.getElementById('metricUptime');
  const metricProfile = document.getElementById('metricProfile');
  const metricSystem = document.getElementById('metricSystem');
  const startBtn = document.getElementById('startBtn');
  const stopBtn = document.getElementById('stopBtn');
  const restartBtn = document.getElementById('restartBtn');
  const openLink = document.getElementById('openLink');
  const feedback = document.getElementById('feedback');
  const dirtyNote = document.getElementById('dirtyNote');
  const logsPre = document.getElementById('logsPre');
  const refreshLogsBtn = document.getElementById('refreshLogsBtn');
  const footerStatus = document.getElementById('footerStatus');

  const mapSelect = document.getElementById('mapSelect');
  const qualitySelect = document.getElementById('qualitySelect');
  const fpsSelect = document.getElementById('fpsSelect');
  const bitrateSelect = document.getElementById('bitrateSelect');
  const hidpiSelect = document.getElementById('hidpiSelect');

  let lastStatus = null;
  let actionBusy = false;
  let pollTimer = null;
  let prefsLoadedFromUser = false;

  function loadPrefs() {
    try {
      const raw = localStorage.getItem(PREFS_KEY) ?? localStorage.getItem('hikeahead_ctl_prefs') ?? localStorage.getItem('hikemaker_ctl_prefs'); // from before the game was renamed
      if (!raw) return null;
      const parsed = JSON.parse(raw);
      return parsed && typeof parsed === 'object' ? parsed : null;
    } catch {
      return null;
    }
  }

  function savePrefs(cfg) {
    try {
      localStorage.setItem(PREFS_KEY, JSON.stringify(cfg));
    } catch {
      // Ignore storage errors (e.g. private browsing restrictions).
    }
  }

  function applyConfigToForm(cfg) {
    if (!cfg) return;
    if (mapSelect && ['tatry', 'nizke_tatry', 'slovensky_raj', 'velicka', 'teryho', 'wilderness'].includes(cfg.map)) {
      mapSelect.value = cfg.map;
    }
    if (['laptop', 'low', 'high', 'ultra'].includes(cfg.quality)) {
      qualitySelect.value = cfg.quality;
    }
    if ([30, 45, 60].includes(Number(cfg.fps))) {
      fpsSelect.value = String(cfg.fps);
    }
    if (['8000', '12000', '18000', '25000'].includes(String(cfg.bitrate))) {
      bitrateSelect.value = String(cfg.bitrate);
    }
    hidpiSelect.value = cfg.hidpi ? 'true' : 'false';
  }

  function readFormConfig() {
    return {
      map: mapSelect ? mapSelect.value : 'tatry',
      quality: qualitySelect.value,
      fps: Number(fpsSelect.value),
      bitrate: Number(bitrateSelect.value),
      hidpi: hidpiSelect.value === 'true',
    };
  }

  function configsEqual(a, b) {
    if (!a || !b) return true;
    return (
      (a.map || 'tatry') === (b.map || 'tatry') &&
      a.quality === b.quality &&
      Number(a.fps) === Number(b.fps) &&
      Number(a.bitrate) === Number(b.bitrate) &&
      Boolean(a.hidpi) === Boolean(b.hidpi)
    );
  }

  function formatUptime(sec) {
    if (sec === null || sec === undefined || Number.isNaN(sec)) return '—';
    const total = Math.max(0, Math.floor(sec));
    const h = Math.floor(total / 3600);
    const m = Math.floor((total % 3600) / 60);
    const s = total % 60;
    if (h > 0) return `${h}h ${m}m`;
    if (m > 0) return `${m}m ${s}s`;
    return `${s}s`;
  }

  function formatProfile(cfg) {
    if (!cfg) return '—';
    const mapNames = { tatry: 'Západné a Vysoké Tatry', nizke_tatry: 'Nízke Tatry', slovensky_raj: 'Slovenský raj', velicka: 'Velická', teryho: 'Téryho', wilderness: 'Wilderness' };
    const mapLbl = mapNames[cfg.map] || 'Vysoké Tatry (celá)';
    const scale = cfg.hidpi ? '2×' : '1×';
    const kbps = cfg.bitrate ? `${Math.round(cfg.bitrate / 1000)}M` : '';
    return `${mapLbl} · ${cfg.quality} · ${cfg.fps} fps · ${kbps} · ${scale}`;
  }

  function formatSystem(sys) {
    if (!sys) return '—';
    const parts = [];
    if (sys.gpu_busy_pct !== null && sys.gpu_busy_pct !== undefined) {
      parts.push(`GPU ${sys.gpu_busy_pct}%`);
    }
    if (sys.mem_avail_mb !== null && sys.mem_avail_mb !== undefined) {
      const gb = (sys.mem_avail_mb / 1024).toFixed(1);
      parts.push(`${gb} GB voľná`);
    }
    if (!parts.length && sys.load1 !== null && sys.load1 !== undefined) {
      parts.push(`load ${sys.load1}`);
    }
    return parts.join(' · ') || '—';
  }

  function showFeedback(text, kind) {
    if (!text) {
      feedback.hidden = true;
      feedback.textContent = '';
      feedback.className = 'feedback';
      return;
    }
    feedback.hidden = false;
    feedback.textContent = text;
    feedback.className = kind ? `feedback ${kind}` : 'feedback';
  }

  function updateDirtyNote() {
    if (!lastStatus || !lastStatus.running) {
      dirtyNote.hidden = true;
      return;
    }
    dirtyNote.hidden = configsEqual(readFormConfig(), lastStatus.config);
  }

  function setButtonsDisabled(status) {
    const busy = actionBusy || Boolean(status && status.busy);
    const running = Boolean(status && status.running);
    const portReady = Boolean(status && status.port_ready);

    if (!status) {
      startBtn.disabled = true;
      stopBtn.disabled = true;
      restartBtn.disabled = true;
      openLink.setAttribute('aria-disabled', 'true');
      return;
    }

    startBtn.disabled = busy || running;
    stopBtn.disabled = busy || !running;
    restartBtn.disabled = busy || !running;
    if (running && portReady) {
      openLink.removeAttribute('aria-disabled');
    } else {
      openLink.setAttribute('aria-disabled', 'true');
    }
  }

  function renderStatus(data) {
    lastStatus = data;

    if (!prefsLoadedFromUser && data.config) {
      applyConfigToForm(data.config);
      prefsLoadedFromUser = true;
    }

    if (data.state === 'running') {
      statusBadge.className = 'badge ok';
      statusBadge.textContent = '● Beží';
    } else if (data.state === 'starting') {
      statusBadge.className = 'badge starting';
      statusBadge.textContent = '◌ Štartuje…';
    } else {
      statusBadge.className = 'badge off';
      statusBadge.textContent = '● Zastavené';
    }

    const pidText = data.pid ? `PID ${data.pid}` : '—';
    const godotText = data.godot_running ? 'Godot OK' : (data.running ? 'Godot štartuje' : 'off');
    metricProcs.textContent = data.pid ? `${pidText} (${godotText})` : 'Zastavené';
    metricUptime.textContent = data.running ? formatUptime(data.uptime_sec) : '—';
    metricProfile.textContent = formatProfile(data.config);
    metricSystem.textContent = formatSystem(data.system);

    if (data.stream_url) {
      openLink.href = data.stream_url;
    }

    logsPre.textContent = data.log_tail || 'Zatiaľ žiadne logy.';
    updateDirtyNote();
    setButtonsDisabled(data);

    const ts = data.updated_at ? new Date(data.updated_at).toLocaleTimeString('sk-SK') : '—';
    footerStatus.textContent = `Naposledy obnovené: ${ts} · API: ${API_BASE || window.location.origin}`;
  }

  function renderOffline(err) {
    lastStatus = null;
    statusBadge.className = 'badge unknown';
    statusBadge.textContent = '⚠ Ovládač nedostupný';
    metricProcs.textContent = '—';
    metricUptime.textContent = '—';
    metricProfile.textContent = '—';
    metricSystem.textContent = '—';
    dirtyNote.hidden = true;
    setButtonsDisabled(null);
    footerStatus.textContent = `Nepodarilo sa pripojiť k ovládaču (${err.message}).`;
  }

  async function fetchStatus() {
    try {
      const res = await fetch(`${API_BASE}/api/status`, { cache: 'no-store' });
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      const data = await res.json();
      renderStatus(data);
    } catch (err) {
      renderOffline(err);
    }
  }

  async function runAction(endpoint, body, pendingText, okText) {
    if (actionBusy) return;
    actionBusy = true;
    setButtonsDisabled(lastStatus);
    showFeedback(pendingText, '');

    try {
      const opts = {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'X-AhoyPeaks-Control': '1',
        },
        body: body ? JSON.stringify(body) : '{}',
      };
      const res = await fetch(`${API_BASE}${endpoint}`, opts);
      const data = await res.json().catch(() => ({}));
      if (data && data.status) {
        renderStatus(data.status);
      }
      if (!res.ok || data.ok === false) {
        showFeedback(data.error || `Operácia zlyhala (HTTP ${res.status}).`, 'error');
      } else {
        showFeedback(okText, 'ok');
      }
    } catch (err) {
      showFeedback(`Chyba spojenia s ovládačom: ${err.message}`, 'error');
    } finally {
      actionBusy = false;
      setButtonsDisabled(lastStatus);
      fetchStatus();
    }
  }

  function handleSettingChange() {
    prefsLoadedFromUser = true;
    savePrefs(readFormConfig());
    updateDirtyNote();
  }

  [mapSelect, qualitySelect, fpsSelect, bitrateSelect, hidpiSelect].forEach((el) => {
    if (el) el.addEventListener('change', handleSettingChange);
  });

  startBtn.addEventListener('click', () => {
    const cfg = readFormConfig();
    savePrefs(cfg);
    runAction('/api/start', cfg, 'Spúšťam AhoyPeaks 3D…', 'AhoyPeaks 3D beží — môžeš ho otvoriť cez HTTPS.');
  });

  stopBtn.addEventListener('click', () => {
    runAction('/api/stop', null, 'Zastavujem AhoyPeaks 3D…', 'Hra bola zastavená.');
  });

  restartBtn.addEventListener('click', () => {
    const cfg = readFormConfig();
    savePrefs(cfg);
    runAction('/api/restart', cfg, 'Reštartujem AhoyPeaks 3D…', 'Hra bola reštartovaná s novými nastaveniami.');
  });

  refreshLogsBtn.addEventListener('click', (e) => {
    e.preventDefault();
    e.stopPropagation();
    fetchStatus();
  });

  function startPolling() {
    if (pollTimer) return;
    pollTimer = setInterval(() => {
      if (!document.hidden && !actionBusy) {
        fetchStatus();
      }
    }, POLL_INTERVAL_MS);
  }

  document.addEventListener('visibilitychange', () => {
    if (!document.hidden && !actionBusy) {
      fetchStatus();
    }
  });

  const savedPrefs = loadPrefs();
  if (savedPrefs) {
    applyConfigToForm(savedPrefs);
    prefsLoadedFromUser = true;
  }

  fetchStatus();
  startPolling();
})();
