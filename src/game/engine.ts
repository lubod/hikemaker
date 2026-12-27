import * as THREE from 'three';
import { AtmosphereSystem } from './atmosphere';
import { SoundscapeAudio } from './audio';
import { BUILDING_CATALOG, BuildingSystem } from './buildings';
import { DualCameraController } from './camera';
import { NatureSystem } from './nature';
import { TerrainSystem } from './terrain';
import { ASPHALT_STEP_COST, DIRT_STEP_COST, TrailSystem } from './trails';
import type {
  BuildingId,
  CameraMode,
  Landmark,
  ParkMetrics,
  SaveData,
  ToastMessage,
  ToolId,
  TrailSurface
} from './types';
import { VisitorSystem } from './visitors';
import { WildlifeSystem } from './wildlife';

const SAVE_KEY = 'hikemaker_save_v1';

export interface EngineCallbacks {
  onMetrics: (metrics: ParkMetrics) => void;
  onToast: (toast: ToastMessage) => void;
  onModeChange: (mode: CameraMode) => void;
  onToolChange: (tool: ToolId) => void;
  onPointerLockChange: (locked: boolean) => void;
  onBlazeChange: (enabled: boolean) => void;
  onHudTick: (info: {
    heading: string;
    elevation: number;
    nearestLandmark: { name: string; distance: number } | null;
    timeOfDay: number;
    day0Peek: boolean;
    wildlifeOverlay: boolean;
    slopeOverlay: boolean;
    muted: boolean;
  }) => void;
}

export class HikeMakerEngine {
  readonly renderer: THREE.WebGLRenderer;
  readonly scene: THREE.Scene;
  readonly camera: THREE.PerspectiveCamera;

  readonly terrain: TerrainSystem;
  readonly wildlife: WildlifeSystem;
  readonly nature: NatureSystem;
  readonly trails: TrailSystem;
  readonly buildings: BuildingSystem;
  readonly visitors: VisitorSystem;
  readonly atmosphere: AtmosphereSystem;
  readonly audio: SoundscapeAudio;
  readonly camCtrl: DualCameraController;

  private budget = 1200;
  private activeTool: ToolId = 'trail-dirt';
  private buildingRotation = 0;
  private blazeWhileWalking = false;
  private lastBlazePos = new THREE.Vector2(18, 92);

  private day0Peek = false;
  private slopeOverlay = false;

  private paintingTrail = false;
  private lastPaintPoint: THREE.Vector2 | null = null;
  private hoverGroundPoint: THREE.Vector3 | null = null;

  private readonly raycaster = new THREE.Raycaster();
  private readonly pointerNdc = new THREE.Vector2();
  private readonly clock = new THREE.Clock();

  private incomeAccum = 0;
  private hudAccum = 0;
  private toastId = 1;
  private rafId = 0;

  private latestMetrics: ParkMetrics;

  constructor(
    private readonly canvas: HTMLCanvasElement,
    private readonly callbacks: EngineCallbacks
  ) {
    this.renderer = new THREE.WebGLRenderer({ canvas, antialias: true, powerPreference: 'high-performance' });
    this.renderer.setPixelRatio(Math.min(window.devicePixelRatio, 2));
    this.renderer.setSize(window.innerWidth, window.innerHeight);
    this.renderer.shadowMap.enabled = true;
    this.renderer.shadowMap.type = THREE.PCFSoftShadowMap;
    this.renderer.toneMapping = THREE.ACESFilmicToneMapping;
    this.renderer.toneMappingExposure = 1.08;

    this.scene = new THREE.Scene();
    this.camera = new THREE.PerspectiveCamera(62, window.innerWidth / window.innerHeight, 0.25, 1400);

    // Lightweight procedural sky PMREM environment map for realistic water/snow/glass reflections
    const pmrem = new THREE.PMREMGenerator(this.renderer);
    const envScene = new THREE.Scene();
    envScene.add(new THREE.HemisphereLight('#bae6fd', '#2e4a28', 1.4));
    const envTex = pmrem.fromScene(envScene, 0.04).texture;
    this.scene.environment = envTex;
    this.scene.environmentIntensity = 0.55;
    pmrem.dispose();

    this.atmosphere = new AtmosphereSystem(this.scene);
    this.terrain = new TerrainSystem();
    this.wildlife = new WildlifeSystem(this.terrain);
    this.nature = new NatureSystem(this.terrain, this.wildlife.getCorridorPolylines());
    this.trails = new TrailSystem(this.terrain, this.nature);
    this.buildings = new BuildingSystem(this.terrain, this.nature);
    this.visitors = new VisitorSystem(this.terrain);
    this.audio = new SoundscapeAudio();

    this.scene.add(
      this.atmosphere.group,
      this.terrain.group,
      this.nature.group,
      this.wildlife.group,
      this.trails.group,
      this.buildings.group,
      this.visitors.group
    );

    this.camCtrl = new DualCameraController(
      this.camera,
      this.canvas,
      this.terrain,
      () => this.audio.playFootstep(),
      (locked) => this.callbacks.onPointerLockChange(locked)
    );

    this.latestMetrics = this.computeMetrics();
    this.bindEvents();
    this.loadSaved();
    this.recomputeParkState();
    this.startLoop();
  }

  private bindEvents(): void {
    const syncRendererSize = () => {
      const w = this.canvas.clientWidth || window.innerWidth;
      const h = this.canvas.clientHeight || window.innerHeight;
      this.camera.aspect = w / h;
      this.camera.updateProjectionMatrix();
      this.renderer.setSize(w, h, false);
    };
    window.addEventListener('resize', syncRendererSize);
    if (typeof ResizeObserver !== 'undefined') {
      new ResizeObserver(syncRendererSize).observe(this.canvas);
    }

    window.addEventListener('keydown', (e) => {
      if (document.querySelector('dialog[open]')) return;
      this.audio.unlock();

      if (e.code === 'Tab') {
        e.preventDefault();
        this.toggleCameraMode();
      } else if (e.code === 'KeyB' && this.camCtrl.mode === 'first-person') {
        this.toggleBlazeTrail();
      } else if (e.code === 'KeyR' && this.camCtrl.mode === 'architect') {
        this.rotateBuilding();
      } else if (e.code === 'KeyX' && this.camCtrl.mode === 'architect') {
        this.setTool('demolish');
      } else if (e.code === 'Escape' && this.camCtrl.mode === 'architect') {
        this.setTool('explore');
      }
    });

    this.canvas.addEventListener('pointerdown', (e) => {
      this.audio.unlock();

      if (this.camCtrl.mode === 'first-person') {
        if (e.button === 0 && !this.camCtrl.isPointerLocked()) {
          this.camCtrl.requestPointerLock();
        }
        return;
      }

      if (e.button !== 0) return;
      const hit = this.raycastTerrain(e.clientX, e.clientY);
      if (!hit) return;

      if (this.day0Peek) {
        this.pushToast('Day 0 Peek Active', 'Turn off Day 0 Peek before editing the park.', 'warning');
        return;
      }

      if (this.activeTool === 'trail-dirt' || this.activeTool === 'trail-asphalt') {
        this.paintingTrail = true;
        this.lastPaintPoint = new THREE.Vector2(hit.x, hit.z);
        return;
      }

      if (this.activeTool === 'demolish') {
        const bRemoved = this.buildings.demolishNear(hit.x, hit.z);
        const tRemoved = !bRemoved ? this.trails.demolishNear(hit.x, hit.z) : false;
        if (bRemoved || tRemoved) {
          this.audio.playDemolish();
          this.recomputeParkState();
          this.pushToast(
            'Cleared',
            bRemoved ? `Removed ${BUILDING_CATALOG[bRemoved.type].name}.` : 'Removed trail segment.',
            'eco'
          );
        }
        return;
      }

      if (this.activeTool in BUILDING_CATALOG) {
        this.tryPlaceBuilding(this.activeTool as BuildingId, hit.x, hit.z);
      }
    });

    this.canvas.addEventListener('pointermove', (e) => {
      if (this.camCtrl.mode !== 'architect') {
        this.hoverGroundPoint = null;
        this.buildings.updatePreview('explore', null, null, 0, this.budget);
        return;
      }

      const hit = this.raycastTerrain(e.clientX, e.clientY);
      this.hoverGroundPoint = hit;
      this.buildings.updatePreview(
        this.activeTool,
        hit ? hit.x : null,
        hit ? hit.z : null,
        this.buildingRotation,
        this.budget
      );

      if (this.paintingTrail && hit && this.lastPaintPoint && !this.day0Peek) {
        const dist = Math.hypot(hit.x - this.lastPaintPoint.x, hit.z - this.lastPaintPoint.y);
        if (dist >= 4.2) {
          const surface: TrailSurface = this.activeTool === 'trail-asphalt' ? 'asphalt' : 'dirt';
          const unit = surface === 'dirt' ? DIRT_STEP_COST : ASPHALT_STEP_COST;
          if (this.budget < unit) {
            this.pushToast('Insufficient Funds', `Need $${unit} to lay more ${surface}.`, 'warning');
            this.paintingTrail = false;
            return;
          }
          const res = this.trails.addPathSegment(
            this.lastPaintPoint.x,
            this.lastPaintPoint.y,
            hit.x,
            hit.z,
            surface,
            this.budget
          );
          if (res.spent > 0) {
            this.budget -= res.spent;
            this.lastPaintPoint.set(hit.x, hit.z);
            this.audio.playBuildEco();
            this.recomputeParkState();
          } else if (res.blockedByWater) {
            this.lastPaintPoint.set(hit.x, hit.z);
          }
        }
      }
    });

    window.addEventListener('pointerup', () => {
      this.paintingTrail = false;
      this.lastPaintPoint = null;
    });
  }

  private raycastTerrain(clientX: number, clientY: number): THREE.Vector3 | null {
    const rect = this.canvas.getBoundingClientRect();
    this.pointerNdc.x = ((clientX - rect.left) / rect.width) * 2 - 1;
    this.pointerNdc.y = -((clientY - rect.top) / rect.height) * 2 + 1;
    this.raycaster.setFromCamera(this.pointerNdc, this.camera);
    const hits = this.raycaster.intersectObject(this.terrain.mesh, false);
    return hits.length > 0 ? hits[0].point : null;
  }

  private tryPlaceBuilding(id: BuildingId, x: number, z: number): void {
    const def = BUILDING_CATALOG[id];
    if (this.budget < def.cost) {
      this.pushToast('Insufficient Funds', `${def.name} costs $${def.cost}.`, 'warning');
      return;
    }

    const check = this.buildings.canPlace(id, x, z);
    if (!check.ok) {
      this.pushToast('Cannot Build Here', check.reason ?? 'Invalid terrain spot.', 'warning');
      return;
    }

    const placed = this.buildings.placeBuilding(id, x, z, this.buildingRotation);
    this.budget -= def.cost;

    if (def.category === 'eco') {
      this.audio.playBuildEco();
      const extra =
        id === 'viewpoint' && placed.scenicScore !== undefined
          ? ` Scenic Score: ${placed.scenicScore}/100.`
          : '';
      this.pushToast(`Built ${def.shortName}`, `${def.description}${extra}`, 'eco');
    } else {
      this.audio.playBuildVegas();
      this.pushToast(`Built ${def.shortName}!`, `Vegas neon spreads across the valley.`, 'vegas');
    }

    this.recomputeParkState();
  }

  toggleCameraMode(): CameraMode {
    const next: CameraMode = this.camCtrl.mode === 'first-person' ? 'architect' : 'first-person';
    this.camCtrl.setMode(next);
    if (next === 'first-person') {
      this.buildings.updatePreview('explore', null, null, 0, this.budget);
    }
    this.callbacks.onModeChange(next);
    return next;
  }

  setTool(tool: ToolId): void {
    this.activeTool = tool;
    this.callbacks.onToolChange(tool);
    if (this.hoverGroundPoint && this.camCtrl.mode === 'architect') {
      this.buildings.updatePreview(
        tool,
        this.hoverGroundPoint.x,
        this.hoverGroundPoint.z,
        this.buildingRotation,
        this.budget
      );
    }
  }

  rotateBuilding(): void {
    this.buildingRotation = (this.buildingRotation + Math.PI / 4) % (Math.PI * 2);
    if (this.hoverGroundPoint && this.camCtrl.mode === 'architect') {
      this.buildings.updatePreview(
        this.activeTool,
        this.hoverGroundPoint.x,
        this.hoverGroundPoint.z,
        this.buildingRotation,
        this.budget
      );
    }
  }

  toggleBlazeTrail(): boolean {
    this.blazeWhileWalking = !this.blazeWhileWalking;
    this.lastBlazePos.set(this.camCtrl.playerPos.x, this.camCtrl.playerPos.z);
    this.callbacks.onBlazeChange(this.blazeWhileWalking);
    this.pushToast(
      this.blazeWhileWalking ? 'Trail Blazing ON' : 'Trail Blazing OFF',
      this.blazeWhileWalking
        ? 'Walk across the mountain to carve a dirt hiking trail ($15/step).'
        : 'Back to pure exploration.',
      'eco'
    );
    return this.blazeWhileWalking;
  }

  toggleDay0Peek(): boolean {
    this.day0Peek = !this.day0Peek;
    this.terrain.setDay0Peek(this.day0Peek);
    this.nature.setDay0Peek(this.day0Peek);
    this.trails.setDay0Peek(this.day0Peek);
    this.buildings.setDay0Peek(this.day0Peek);
    this.visitors.setDay0Peek(this.day0Peek);
    return this.day0Peek;
  }

  toggleWildlifeOverlay(): boolean {
    const next = !this.wildlife.isOverlayVisible();
    this.wildlife.setOverlayVisible(next);
    return next;
  }

  toggleSlopeOverlay(): boolean {
    this.slopeOverlay = !this.slopeOverlay;
    this.terrain.setSlopeOverlay(this.slopeOverlay);
    return this.slopeOverlay;
  }

  setTimeOfDay(hour: number): void {
    this.atmosphere.setTimeOfDay(hour);
  }

  toggleAutoCycle(): boolean {
    this.atmosphere.autoCycle = !this.atmosphere.autoCycle;
    return this.atmosphere.autoCycle;
  }

  toggleMute(): boolean {
    return this.audio.toggleMute();
  }

  saveGame(): void {
    const data: SaveData = {
      version: 1,
      budget: this.budget,
      timeOfDay: this.atmosphere.getTimeOfDay(),
      discoveredIds: this.terrain.landmarks.filter((l) => l.discovered).map((l) => l.id),
      ...this.trails.exportData(),
      buildings: this.buildings.exportData()
    };
    localStorage.setItem(SAVE_KEY, JSON.stringify(data));
    this.pushToast('Park Saved', 'Your valley layout and budget were saved locally.', 'eco');
  }

  private loadSaved(): void {
    const raw = localStorage.getItem(SAVE_KEY);
    if (!raw) return;
    try {
      const data = JSON.parse(raw) as SaveData;
      if (data.version !== 1) return;
      this.budget = data.budget ?? 1200;
      this.atmosphere.setTimeOfDay(data.timeOfDay ?? 9.5);
      const disc = new Set(data.discoveredIds ?? []);
      for (const lm of this.terrain.landmarks) {
        lm.discovered = disc.has(lm.id);
      }
      if (Array.isArray(data.nodes) && Array.isArray(data.edges)) {
        this.trails.importData(data.nodes, data.edges);
      }
      if (Array.isArray(data.buildings)) {
        this.buildings.importData(data.buildings);
      }
    } catch {
      // Ignore corrupt save
    }
  }

  resetValley(): void {
    localStorage.removeItem(SAVE_KEY);
    if (this.day0Peek) this.toggleDay0Peek();
    this.budget = 1200;
    this.atmosphere.setTimeOfDay(9.5);
    this.trails.clearAll();
    this.buildings.clearAll();
    this.visitors.clearAll();
    this.nature.clearAllReasons();
    this.terrain.clearPlayerSurfaces();
    for (const lm of this.terrain.landmarks) {
      lm.discovered = false;
    }
    this.camCtrl.resetPlayerSpawn();
    this.recomputeParkState();
    this.pushToast('Untouched Wilderness Restored', 'Ready for a brand new vision.', 'discovery');
  }

  private pushToast(title: string, detail: string, tone: ToastMessage['tone']): void {
    this.callbacks.onToast({ id: this.toastId++, title, detail, tone });
  }

  private recomputeParkState(): void {
    this.latestMetrics = this.computeMetrics();
    this.callbacks.onMetrics(this.latestMetrics);
  }

  private computeMetrics(): ParkMetrics {
    const placed = this.buildings.getPlaced();
    const trailStats = this.trails.getStats();
    const ecoResult = this.wildlife.evaluateEcology(this.trails.nodes, this.trails.edges, placed);

    if (ecoResult.dumpsterBearEvent) {
      this.pushToast(
        'Dumpster Bear Alert!',
        'A mountain bear wandered out of its forest path to raid the Neon Peak Casino!',
        'warning'
      );
    }

    let ecoScore = 82;
    let vegasScore = 0;
    let buildingIncome = 0;

    for (const b of placed) {
      const def = BUILDING_CATALOG[b.type];
      ecoScore += def.natureImpact;
      vegasScore += def.vegasImpact;
      buildingIncome += def.incomePerTick;
    }

    ecoScore += Math.min(14, Math.floor(trailStats.trailMeters / 35));
    ecoScore -= Math.min(28, Math.floor(trailStats.roadMeters / 22));
    vegasScore += Math.min(35, Math.floor(trailStats.roadMeters / 16));

    // Wildlife bonus/penalty
    ecoScore += Math.round((ecoResult.averageIntegrity - 75) * 0.25);

    const natureHealth = Math.max(0, Math.min(100, Math.round(ecoScore)));
    const vegasIndex = Math.max(0, Math.min(100, Math.round(vegasScore)));

    const visitors = this.visitors.syncPopulation(
      this.trails.nodes,
      this.trails.edges,
      placed,
      vegasIndex,
      trailStats
    );

    const conservationGrant =
      natureHealth >= 70 && vegasIndex < 25 ? Math.round((natureHealth * ecoResult.averageIntegrity) / 280) : 0;
    const visitorIncome =
      visitors.hikers * 4 + visitors.climbers * 7 + visitors.runners * 9 + visitors.tourists * 6;
    const incomeRate = buildingIncome + visitorIncome + conservationGrant;

    const discoveredCount = this.terrain.landmarks.filter((l) => l.discovered).length;

    let parkTitle = 'Untouched Wilderness';
    const hasActivity = placed.length > 0 || trailStats.trailMeters > 10 || trailStats.roadMeters > 10;
    if (hasActivity) {
      if (vegasIndex >= 62) {
        parkTitle = 'Mount Vegas Neon Monster!';
      } else if (vegasIndex >= 32 && natureHealth >= 48) {
        parkTitle = 'Alpine-Vegas Hybrid Resort';
      } else if (vegasIndex >= 32) {
        parkTitle = 'Neon Tourist Strip';
      } else if (natureHealth >= 88 && discoveredCount >= 3 && trailStats.trailMeters >= 55) {
        parkTitle = 'UNESCO Alpine Sanctuary';
      } else if (natureHealth >= 68) {
        parkTitle = 'Alpine Trail National Park';
      } else {
        parkTitle = 'Developing Mountain Reserve';
      }
    }

    return {
      budget: Math.round(this.budget),
      incomeRate,
      natureHealth,
      vegasIndex,
      wildlifeIntegrity: ecoResult.averageIntegrity,
      parkTitle,
      discoveredCount,
      totalLandmarks: this.terrain.landmarks.length,
      trailMeters: trailStats.trailMeters,
      roadMeters: trailStats.roadMeters,
      hasLoop: trailStats.hasLoop,
      visitors
    };
  }

  private checkDiscoveries(): void {
    const px = this.camCtrl.mode === 'first-person' ? this.camCtrl.playerPos.x : this.camera.position.x;
    const pz = this.camCtrl.mode === 'first-person' ? this.camCtrl.playerPos.z : this.camera.position.z;

    let foundAny = false;
    for (const lm of this.terrain.landmarks) {
      if (lm.discovered) continue;
      const dist = Math.hypot(px - lm.x, pz - lm.z);
      if (dist <= lm.discoverRadius && this.camCtrl.mode === 'first-person') {
        lm.discovered = true;
        this.budget += lm.reward;
        this.audio.playDiscovery();
        this.pushToast(
          `Discovered: ${lm.name} (+$${lm.reward})`,
          lm.subtitle,
          'discovery'
        );
        foundAny = true;
      }
    }
    if (foundAny) {
      this.recomputeParkState();
    }
  }

  private findNearestUndiscoveredLandmark(): { name: string; distance: number } | null {
    const px = this.camCtrl.playerPos.x;
    const pz = this.camCtrl.playerPos.z;
    let best: Landmark | null = null;
    let bestD = Infinity;
    for (const lm of this.terrain.landmarks) {
      if (lm.discovered) continue;
      const d = Math.hypot(lm.x - px, lm.z - pz);
      if (d < bestD) {
        bestD = d;
        best = lm;
      }
    }
    return best ? { name: best.name, distance: Math.round(bestD) } : null;
  }

  private startLoop(): void {
    const tick = () => {
      this.rafId = requestAnimationFrame(tick);
      const dt = Math.min(0.05, this.clock.getDelta());
      const elapsed = this.clock.elapsedTime;

      const { movedDistance } = this.camCtrl.update(dt);

      // Walk-to-blaze in First-Person
      if (
        this.camCtrl.mode === 'first-person' &&
        this.blazeWhileWalking &&
        !this.day0Peek &&
        movedDistance > 0
      ) {
        const px = this.camCtrl.playerPos.x;
        const pz = this.camCtrl.playerPos.z;
        if (Math.hypot(px - this.lastBlazePos.x, pz - this.lastBlazePos.y) >= 4.5) {
          if (this.budget >= DIRT_STEP_COST) {
            const res = this.trails.addPathSegment(
              this.lastBlazePos.x,
              this.lastBlazePos.y,
              px,
              pz,
              'dirt',
              this.budget
            );
            if (res.spent > 0) {
              this.budget -= res.spent;
              this.lastBlazePos.set(px, pz);
              this.recomputeParkState();
            }
          } else {
            this.blazeWhileWalking = false;
            this.callbacks.onBlazeChange(false);
            this.pushToast('Out of Funds', 'Trail blazing paused ($15/step).', 'warning');
          }
        }
      }

      this.checkDiscoveries();

      this.atmosphere.update(dt, this.latestMetrics.vegasIndex);
      const isNight = this.atmosphere.isNight();

      this.terrain.update(dt, elapsed);
      this.wildlife.update(dt, elapsed, this.buildings.getPlaced());
      this.trails.updateAtmosphere(isNight);
      this.buildings.update(dt, elapsed, isNight);
      this.visitors.update(
        dt,
        elapsed,
        this.trails.nodes,
        this.trails.edges,
        this.buildings.getPlaced(),
        isNight
      );
      this.audio.update(dt, this.camera.position, this.latestMetrics.natureHealth, this.latestMetrics.vegasIndex);

      // Periodic park income tick every 5 seconds
      this.incomeAccum += dt;
      if (this.incomeAccum >= 5) {
        this.incomeAccum = 0;
        if (this.latestMetrics.incomeRate > 0 && !this.day0Peek) {
          this.budget += this.latestMetrics.incomeRate;
          this.recomputeParkState();
        }
      }

      // Live HUD telemetry update ~6x/sec
      this.hudAccum += dt;
      if (this.hudAccum >= 0.16) {
        this.hudAccum = 0;
        this.callbacks.onHudTick({
          heading: this.camCtrl.getHeadingCardinal(),
          elevation: Math.round(this.terrain.getTerrainHeight(this.camCtrl.playerPos.x, this.camCtrl.playerPos.z)),
          nearestLandmark: this.findNearestUndiscoveredLandmark(),
          timeOfDay: this.atmosphere.getTimeOfDay(),
          day0Peek: this.day0Peek,
          wildlifeOverlay: this.wildlife.isOverlayVisible(),
          slopeOverlay: this.slopeOverlay,
          muted: this.audio.isMuted()
        });
      }

      this.renderer.render(this.scene, this.camera);
    };

    this.rafId = requestAnimationFrame(tick);
  }

  dispose(): void {
    cancelAnimationFrame(this.rafId);
    this.renderer.dispose();
  }
}
