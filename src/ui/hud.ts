import { BUILDING_CATALOG } from '../game/buildings';
import type { HikeMakerEngine } from '../game/engine';
import type { BuildingId, CameraMode, ParkMetrics, ToastMessage, ToolId } from '../game/types';

export class HUDController {
  private engine!: HikeMakerEngine;

  private titleEl!: HTMLElement;
  private budgetEl!: HTMLElement;
  private rateEl!: HTMLElement;
  private natureBar!: HTMLElement;
  private natureVal!: HTMLElement;
  private wildlifeBar!: HTMLElement;
  private wildlifeVal!: HTMLElement;
  private vegasBar!: HTMLElement;
  private vegasVal!: HTMLElement;
  private visitorsEl!: HTMLElement;
  private landmarksEl!: HTMLElement;

  private modeBtn!: HTMLButtonElement;
  private peekBtn!: HTMLButtonElement;
  private muteBtn!: HTMLButtonElement;
  private timeSlider!: HTMLInputElement;
  private timeLabel!: HTMLElement;

  private fpBar!: HTMLElement;
  private archBar!: HTMLElement;
  private compassEl!: HTMLElement;
  private landmarkHintEl!: HTMLElement;
  private pointerHintEl!: HTMLElement;
  private blazeBtn!: HTMLButtonElement;
  private wildlifeOverlayBtn!: HTMLButtonElement;
  private slopeOverlayBtn!: HTMLButtonElement;
  private crosshairEl!: HTMLElement;
  private toastStack!: HTMLElement;

  private toolButtons = new Map<ToolId, HTMLButtonElement>();

  constructor(private readonly root: HTMLElement) {
    this.renderShell();
    this.setupDialogs();
  }

  attachEngine(engine: HikeMakerEngine): void {
    this.engine = engine;
  }

  private renderShell(): void {
    const ecoBuildings = (['trailhead', 'bridge', 'viewpoint', 'crag', 'hut'] as BuildingId[]).map(
      (id) => BUILDING_CATALOG[id]
    );
    const vegasBuildings = (['casino', 'billboard', 'parking', 'gondola', 'skywalk'] as BuildingId[]).map(
      (id) => BUILDING_CATALOG[id]
    );

    this.root.innerHTML = `
      <header class="top-bar">
        <div class="brand-cluster">
          <div class="park-badge">
            <span class="brand-dot"></span>
            <span id="park-title">Untouched Wilderness</span>
          </div>
          <div class="budget-pill">
            <span id="budget-val">$1,200</span>
            <span id="rate-val" class="rate-pos">+$0/5s</span>
          </div>
        </div>

        <div class="meters-cluster">
          <div class="meter" title="Natural Park Health">
            <span class="meter-lbl">Nature</span>
            <div class="meter-track"><div id="nature-bar" class="meter-fill meter-eco" style="width:82%"></div></div>
            <span id="nature-val" class="meter-num">82%</span>
          </div>
          <div class="meter" title="Wildlife Corridor Integrity">
            <span class="meter-lbl">Wildlife</span>
            <div class="meter-track"><div id="wildlife-bar" class="meter-fill meter-wild" style="width:100%"></div></div>
            <span id="wildlife-val" class="meter-num">100%</span>
          </div>
          <div class="meter" title="Las Vegas Commercialization">
            <span class="meter-lbl">Vegas</span>
            <div class="meter-track"><div id="vegas-bar" class="meter-fill meter-vegas" style="width:0%"></div></div>
            <span id="vegas-val" class="meter-num">0%</span>
          </div>
        </div>

        <div class="stats-cluster">
          <div class="stat-pill" id="visitors-pill" title="Active Visitors">0 Visitors</div>
          <div class="stat-pill" id="landmarks-pill" title="Discovered Landmarks">0/6 Sights</div>
        </div>

        <div class="util-cluster">
          <button type="button" id="mode-btn" class="btn-mode">3D Builder (Tab)</button>
          <button type="button" id="peek-btn" class="btn-util" title="Toggle Day 0 Untouched Peek">Day 0</button>
          <div class="time-pill">
            <span id="time-label">09:30</span>
            <input id="time-slider" type="range" min="0" max="23.5" step="0.5" value="9.5" aria-label="Time of Day" />
          </div>
          <button type="button" id="mute-btn" class="btn-util" title="Toggle Sound">🔊</button>
          <button type="button" id="save-btn" class="btn-util" title="Save Park">Save</button>
          <button type="button" id="reset-btn" class="btn-util" title="Reset Valley">Reset</button>
          <button type="button" id="guide-btn" class="btn-util btn-help" title="Field Guide">?</button>
        </div>
      </header>

      <div id="crosshair" class="crosshair" aria-hidden="true"></div>
      <div id="toast-stack" class="toast-stack" aria-live="polite"></div>

      <footer id="fp-bar" class="bottom-bar fp-bar">
        <div class="fp-telemetry">
          <span id="compass-val" class="telemetry-chip">N • 11m</span>
          <span id="landmark-hint" class="telemetry-chip telemetry-hint">Scout the valley to discover sights</span>
          <span id="pointer-hint" class="telemetry-sub">Click 3D view for mouse-look • Right-drag or Q/E to turn</span>
        </div>
        <div class="fp-actions">
          <button type="button" id="blaze-btn" class="btn-blaze">Blaze Trail (B): OFF</button>
          <button type="button" id="fp-to-arch-btn" class="btn-mode-cta">Open 3D Architect (Tab)</button>
        </div>
      </footer>

      <footer id="arch-bar" class="bottom-bar arch-bar hidden">
        <div class="arch-controls-row">
          <div class="tool-group">
            <button type="button" class="tool-btn" data-tool="explore">Explore (Esc)</button>
            <button type="button" class="tool-btn active" data-tool="trail-dirt">Dirt Trail ($15)</button>
            <button type="button" class="tool-btn tool-vegas-btn" data-tool="trail-asphalt">Asphalt Road ($40)</button>
            <button type="button" class="tool-btn tool-danger" data-tool="demolish">Demolish (X)</button>
          </div>
          <div class="tool-group">
            <button type="button" id="rotate-btn" class="btn-util">Rotate (R)</button>
            <button type="button" id="wildlife-overlay-btn" class="btn-util">Wildlife Paths</button>
            <button type="button" id="slope-overlay-btn" class="btn-util">Slope Map</button>
          </div>
        </div>

        <div class="palette-row">
          <div class="palette-group palette-eco">
            <span class="palette-tag">Natural Park</span>
            ${ecoBuildings
              .map(
                (b) =>
                  `<button type="button" class="tool-btn" data-tool="${b.id}" title="${b.description}">${b.shortName} <em>$${b.cost}</em></button>`
              )
              .join('')}
          </div>
          <div class="palette-group palette-vegas">
            <span class="palette-tag">Las Vegas Monster</span>
            ${vegasBuildings
              .map(
                (b) =>
                  `<button type="button" class="tool-btn tool-vegas-btn" data-tool="${b.id}" title="${b.description}">${b.shortName} <em>$${b.cost}</em></button>`
              )
              .join('')}
          </div>
        </div>
      </footer>
    `;

    this.titleEl = this.root.querySelector('#park-title')!;
    this.budgetEl = this.root.querySelector('#budget-val')!;
    this.rateEl = this.root.querySelector('#rate-val')!;
    this.natureBar = this.root.querySelector('#nature-bar')!;
    this.natureVal = this.root.querySelector('#nature-val')!;
    this.wildlifeBar = this.root.querySelector('#wildlife-bar')!;
    this.wildlifeVal = this.root.querySelector('#wildlife-val')!;
    this.vegasBar = this.root.querySelector('#vegas-bar')!;
    this.vegasVal = this.root.querySelector('#vegas-val')!;
    this.visitorsEl = this.root.querySelector('#visitors-pill')!;
    this.landmarksEl = this.root.querySelector('#landmarks-pill')!;

    this.modeBtn = this.root.querySelector('#mode-btn')!;
    this.peekBtn = this.root.querySelector('#peek-btn')!;
    this.muteBtn = this.root.querySelector('#mute-btn')!;
    this.timeSlider = this.root.querySelector('#time-slider')!;
    this.timeLabel = this.root.querySelector('#time-label')!;

    this.fpBar = this.root.querySelector('#fp-bar')!;
    this.archBar = this.root.querySelector('#arch-bar')!;
    this.compassEl = this.root.querySelector('#compass-val')!;
    this.landmarkHintEl = this.root.querySelector('#landmark-hint')!;
    this.pointerHintEl = this.root.querySelector('#pointer-hint')!;
    this.blazeBtn = this.root.querySelector('#blaze-btn')!;
    this.wildlifeOverlayBtn = this.root.querySelector('#wildlife-overlay-btn')!;
    this.slopeOverlayBtn = this.root.querySelector('#slope-overlay-btn')!;
    this.crosshairEl = this.root.querySelector('#crosshair')!;
    this.toastStack = this.root.querySelector('#toast-stack')!;

    this.root.querySelectorAll<HTMLButtonElement>('[data-tool]').forEach((btn) => {
      const tool = btn.dataset.tool as ToolId;
      this.toolButtons.set(tool, btn);
      btn.addEventListener('click', () => {
        this.engine.setTool(tool);
      });
    });

    this.modeBtn.addEventListener('click', () => this.engine.toggleCameraMode());
    this.root.querySelector('#fp-to-arch-btn')!.addEventListener('click', () => this.engine.toggleCameraMode());
    this.blazeBtn.addEventListener('click', () => this.engine.toggleBlazeTrail());
    this.peekBtn.addEventListener('click', () => this.engine.toggleDay0Peek());
    this.root.querySelector('#rotate-btn')!.addEventListener('click', () => this.engine.rotateBuilding());
    this.wildlifeOverlayBtn.addEventListener('click', () => this.engine.toggleWildlifeOverlay());
    this.slopeOverlayBtn.addEventListener('click', () => this.engine.toggleSlopeOverlay());
    this.muteBtn.addEventListener('click', () => {
      const muted = this.engine.toggleMute();
      this.muteBtn.textContent = muted ? '🔇' : '🔊';
    });
    this.root.querySelector('#save-btn')!.addEventListener('click', () => this.engine.saveGame());

    this.timeSlider.addEventListener('input', () => {
      this.engine.setTimeOfDay(parseFloat(this.timeSlider.value));
    });
  }

  private setupDialogs(): void {
    const guideDialog = document.getElementById('guide-dialog') as HTMLDialogElement;
    const resetDialog = document.getElementById('reset-dialog') as HTMLDialogElement;

    this.root.querySelector('#guide-btn')!.addEventListener('click', () => {
      if (document.pointerLockElement) document.exitPointerLock();
      guideDialog.showModal();
    });

    this.root.querySelector('#reset-btn')!.addEventListener('click', () => {
      if (document.pointerLockElement) document.exitPointerLock();
      resetDialog.showModal();
    });

    resetDialog.addEventListener('close', () => {
      if (resetDialog.returnValue === 'confirm') {
        this.engine.resetValley();
      }
      resetDialog.returnValue = '';
    });

    // Safari / older browser light-dismiss fallback for closedby="any"
    if (!('closedBy' in HTMLDialogElement.prototype)) {
      const outside = (e: PointerEvent, dialog: HTMLDialogElement) => {
        const r = dialog.getBoundingClientRect();
        return e.clientX < r.left || e.clientX > r.right || e.clientY < r.top || e.clientY > r.bottom;
      };
      for (const dialog of document.querySelectorAll<HTMLDialogElement>('dialog[closedby="any"]')) {
        let pressedOutside = false;
        dialog.addEventListener('pointerdown', (e) => {
          pressedOutside = outside(e, dialog);
        });
        dialog.addEventListener('pointerup', (e) => {
          if (pressedOutside && outside(e, dialog)) dialog.close();
        });
      }
    }
  }

  updateMetrics(m: ParkMetrics): void {
    this.titleEl.textContent = m.parkTitle;
    this.budgetEl.textContent = `$${m.budget.toLocaleString()}`;
    this.rateEl.textContent = `+$${m.incomeRate}/5s`;

    this.natureBar.style.width = `${m.natureHealth}%`;
    this.natureVal.textContent = `${m.natureHealth}%`;
    this.wildlifeBar.style.width = `${m.wildlifeIntegrity}%`;
    this.wildlifeVal.textContent = `${m.wildlifeIntegrity}%`;
    this.vegasBar.style.width = `${m.vegasIndex}%`;
    this.vegasVal.textContent = `${m.vegasIndex}%`;

    this.visitorsEl.textContent =
      m.visitors.total === 0
        ? '0 Visitors'
        : `${m.visitors.total} Visitors (${m.visitors.hikers}H · ${m.visitors.climbers}C · ${m.visitors.runners}R · ${m.visitors.tourists}V)`;
    this.landmarksEl.textContent = `${m.discoveredCount}/${m.totalLandmarks} Sights`;
  }

  updateMode(mode: CameraMode): void {
    const isFp = mode === 'first-person';
    this.fpBar.classList.toggle('hidden', !isFp);
    this.archBar.classList.toggle('hidden', isFp);
    this.crosshairEl.classList.toggle('hidden', !isFp);
    this.modeBtn.textContent = isFp ? '3D Builder (Tab)' : 'First-Person (Tab)';
  }

  updateTool(tool: ToolId): void {
    for (const [id, btn] of this.toolButtons) {
      btn.classList.toggle('active', id === tool);
    }
  }

  updatePointerLock(locked: boolean): void {
    this.pointerHintEl.textContent = locked
      ? 'Mouse-look active • Esc to release cursor'
      : 'Click 3D view for mouse-look • Right-drag or Q/E to turn';
  }

  updateBlaze(enabled: boolean): void {
    this.blazeBtn.textContent = `Blaze Trail (B): ${enabled ? 'ON' : 'OFF'}`;
    this.blazeBtn.classList.toggle('active', enabled);
  }

  updateTick(info: {
    heading: string;
    elevation: number;
    nearestLandmark: { name: string; distance: number } | null;
    timeOfDay: number;
    day0Peek: boolean;
    wildlifeOverlay: boolean;
    slopeOverlay: boolean;
    muted: boolean;
  }): void {
    this.compassEl.textContent = `${info.heading} • ${info.elevation}m`;
    this.landmarkHintEl.textContent = info.nearestLandmark
      ? `Nearest sight: ${info.nearestLandmark.name} (${info.nearestLandmark.distance}m)`
      : 'All 6 valley landmarks discovered!';

    const h = Math.floor(info.timeOfDay);
    const min = Math.round((info.timeOfDay - h) * 60)
      .toString()
      .padStart(2, '0');
    this.timeLabel.textContent = `${h.toString().padStart(2, '0')}:${min}`;
    if (document.activeElement !== this.timeSlider) {
      this.timeSlider.value = info.timeOfDay.toString();
    }

    this.peekBtn.classList.toggle('active', info.day0Peek);
    this.wildlifeOverlayBtn.classList.toggle('active', info.wildlifeOverlay);
    this.slopeOverlayBtn.classList.toggle('active', info.slopeOverlay);
    this.muteBtn.textContent = info.muted ? '🔇' : '🔊';
  }

  pushToast(toast: ToastMessage): void {
    const el = document.createElement('div');
    el.className = `toast toast-${toast.tone}`;
    el.innerHTML = `<strong>${toast.title}</strong><span>${toast.detail}</span>`;
    this.toastStack.appendChild(el);
    window.setTimeout(() => {
      el.classList.add('toast-out');
      window.setTimeout(() => el.remove(), 350);
    }, 4200);
  }
}
