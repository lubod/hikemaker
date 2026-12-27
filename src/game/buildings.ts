import * as THREE from 'three';
import { NatureSystem } from './nature';
import { TerrainSystem, WATER_Y } from './terrain';
import type { BuildingDefinition, BuildingId, PlacedBuilding, ToolId } from './types';

export const BUILDING_CATALOG: Record<BuildingId, BuildingDefinition> = {
  trailhead: {
    id: 'trailhead',
    name: 'Trailhead Arch',
    shortName: 'Trailhead',
    category: 'eco',
    cost: 150,
    footprintRadius: 3.4,
    clearRadius: 4.8,
    incomePerTick: 12,
    natureImpact: 6,
    vegasImpact: 0,
    description: 'Timber welcome arch & map board. Spawns Hikers onto connected trails.'
  },
  bridge: {
    id: 'bridge',
    name: 'Timber & Wildlife Bridge',
    shortName: 'Bridge',
    category: 'eco',
    cost: 200,
    footprintRadius: 4.2,
    clearRadius: 3.8,
    incomePerTick: 10,
    natureImpact: 10,
    vegasImpact: 0,
    description: 'Spans streams & shields nearby wildlife corridors (+integrity protection).'
  },
  viewpoint: {
    id: 'viewpoint',
    name: 'Scenic Viewpoint',
    shortName: 'Viewpoint',
    category: 'eco',
    cost: 220,
    footprintRadius: 3.2,
    clearRadius: 4.2,
    incomePerTick: 18,
    natureImpact: 8,
    vegasImpact: 0,
    description: 'Overlook deck scored live by visible lakes, waterfalls, cliffs & peaks.'
  },
  crag: {
    id: 'crag',
    name: 'Climbing Crag Base',
    shortName: 'Climb Crag',
    category: 'eco',
    cost: 300,
    footprintRadius: 3.6,
    clearRadius: 4.4,
    incomePerTick: 24,
    natureImpact: 8,
    vegasImpact: 0,
    description: 'Bolted ropes & crash pads near steep granite. Spawns Rock Climbers!'
  },
  hut: {
    id: 'hut',
    name: 'Alpine Refuge Hut',
    shortName: 'Alpine Hut',
    category: 'eco',
    cost: 450,
    footprintRadius: 4.8,
    clearRadius: 6.2,
    incomePerTick: 32,
    natureImpact: 12,
    vegasImpact: 0,
    description: 'Warm stone & timber shelter. Unlocks night-running Ultra-Runners!'
  },
  casino: {
    id: 'casino',
    name: 'Neon Peak Casino',
    shortName: 'Casino',
    category: 'vegas',
    cost: 650,
    footprintRadius: 8.2,
    clearRadius: 11.0,
    incomePerTick: 78,
    natureImpact: -18,
    vegasImpact: 26,
    description: 'Flashing neon hotel & rotating sky searchlights. Huge cash, ruins views!'
  },
  billboard: {
    id: 'billboard',
    name: 'Cliffside Neon Billboard',
    shortName: 'Billboard',
    category: 'vegas',
    cost: 280,
    footprintRadius: 3.4,
    clearRadius: 5.0,
    incomePerTick: 30,
    natureImpact: -8,
    vegasImpact: 12,
    description: 'Giant cycling neon buffet ad. Steady ad money, photobombs vistas.'
  },
  parking: {
    id: 'parking',
    name: 'Parking Garage & Helipad',
    shortName: 'Garage+Heli',
    category: 'vegas',
    cost: 550,
    footprintRadius: 7.5,
    clearRadius: 9.8,
    incomePerTick: 52,
    natureImpact: -14,
    vegasImpact: 20,
    description: 'Concrete garage with a circling tour helicopter. Swarms Vegas Tourists.'
  },
  gondola: {
    id: 'gondola',
    name: 'Summit Gondola Lift',
    shortName: 'Gondola',
    category: 'vegas',
    cost: 750,
    footprintRadius: 5.2,
    clearRadius: 6.8,
    incomePerTick: 64,
    natureImpact: -12,
    vegasImpact: 18,
    description: 'Auto-links uphill to an upper peak tower with neon cabins cycling nonstop.'
  },
  skywalk: {
    id: 'skywalk',
    name: 'Neon Waterfall Skywalk',
    shortName: 'Skywalk',
    category: 'vegas',
    cost: 500,
    footprintRadius: 4.6,
    clearRadius: 5.6,
    incomePerTick: 48,
    natureImpact: -11,
    vegasImpact: 16,
    description: 'Glass selfie deck with pulsing magenta/cyan floodlights.'
  }
};

interface BuildingInstance {
  data: PlacedBuilding;
  mesh: THREE.Group;
  animate?: (dt: number, elapsed: number, isNight: boolean) => void;
}

export class BuildingSystem {
  readonly group = new THREE.Group();
  readonly instances: BuildingInstance[] = [];

  private previewGroup = new THREE.Group();
  private previewRing: THREE.Mesh;
  private previewGhost: THREE.Mesh;
  private nextId = 1;

  constructor(
    private readonly terrain: TerrainSystem,
    private readonly nature: NatureSystem
  ) {
    const ringGeo = new THREE.RingGeometry(2.8, 3.4, 32);
    ringGeo.rotateX(-Math.PI / 2);
    this.previewRing = new THREE.Mesh(
      ringGeo,
      new THREE.MeshBasicMaterial({ color: '#22c55e', side: THREE.DoubleSide, transparent: true, opacity: 0.85 })
    );
    this.previewGhost = new THREE.Mesh(
      new THREE.BoxGeometry(3.2, 3.2, 3.2),
      new THREE.MeshBasicMaterial({ color: '#22c55e', transparent: true, opacity: 0.32, wireframe: true })
    );
    this.previewGhost.position.y = 1.6;
    this.previewGroup.add(this.previewRing, this.previewGhost);
    this.previewGroup.visible = false;
    this.group.add(this.previewGroup);
  }

  getPlaced(): PlacedBuilding[] {
    return this.instances.map((inst) => inst.data);
  }

  canPlace(id: BuildingId, x: number, z: number): { ok: boolean; reason?: string } {
    if (Math.abs(x) > 144 || Math.abs(z) > 144) {
      return { ok: false, reason: 'Too close to valley boundary' };
    }
    const def = BUILDING_CATALOG[id];
    const y = this.terrain.getTerrainHeight(x, z);
    const inWater = this.terrain.isWaterAt(x, z);

    if (id === 'bridge' || id === 'skywalk') {
      if (y < WATER_Y - 3.5) return { ok: false, reason: 'Too deep for pilings' };
    } else if (inWater) {
      return { ok: false, reason: 'Cannot build directly in water' };
    }

    const slope = this.terrain.getTerrainSlopeDeg(x, z);
    if (id === 'casino' || id === 'parking') {
      if (slope > 28) return { ok: false, reason: 'Too steep for mega-structure' };
    } else if (id !== 'crag' && id !== 'skywalk' && slope > 42) {
      return { ok: false, reason: 'Cliff too steep' };
    }

    for (const inst of this.instances) {
      const otherDef = BUILDING_CATALOG[inst.data.type];
      const minGap = def.footprintRadius + otherDef.footprintRadius + 1.5;
      if (Math.hypot(inst.data.x - x, inst.data.z - z) < minGap) {
        return { ok: false, reason: 'Overlaps existing structure' };
      }
    }

    return { ok: true };
  }

  updatePreview(tool: ToolId, x: number | null, z: number | null, rotation: number, budget: number): void {
    if (x === null || z === null || !(tool in BUILDING_CATALOG)) {
      this.previewGroup.visible = false;
      return;
    }

    const id = tool as BuildingId;
    const def = BUILDING_CATALOG[id];
    const check = this.canPlace(id, x, z);
    const affordable = budget >= def.cost;
    const valid = check.ok && affordable;

    const y = Math.max(this.terrain.getTerrainHeight(x, z), WATER_Y + 0.1);
    this.previewGroup.position.set(x, y + 0.15, z);
    this.previewGroup.rotation.y = rotation;
    const scale = def.footprintRadius / 3.2;
    this.previewRing.scale.setScalar(scale);
    this.previewGhost.scale.set(scale * 1.4, id === 'casino' ? 3.4 : 1.2, scale * 1.4);

    const col = valid ? (def.category === 'vegas' ? '#f43f5e' : '#22c55e') : '#ef4444';
    (this.previewRing.material as THREE.MeshBasicMaterial).color.set(col);
    (this.previewGhost.material as THREE.MeshBasicMaterial).color.set(col);
    this.previewGroup.visible = true;
  }

  placeBuilding(
    id: BuildingId,
    x: number,
    z: number,
    rotation: number,
    existing?: PlacedBuilding
  ): PlacedBuilding {
    const def = BUILDING_CATALOG[id];
    const y = Math.max(this.terrain.getTerrainHeight(x, z), WATER_Y + 0.05);

    const data: PlacedBuilding = existing
      ? { ...existing }
      : {
          id: `bld-${this.nextId++}`,
          type: id,
          x,
          y,
          z,
          rotation
        };

    // Clear forest and flatten pad for large structures
    this.nature.clearNatureInRadius(x, z, def.clearRadius, data.id);
    if (def.category === 'vegas' && (id === 'casino' || id === 'parking')) {
      this.terrain.paintSurface(x, z, def.footprintRadius * 1.15, 4, y);
    } else if (id === 'hut' || id === 'trailhead') {
      this.terrain.paintSurface(x, z, def.footprintRadius * 0.9, 2, y);
    }

    if (id === 'crag' && !data.cliffAnchor) {
      data.cliffAnchor = this.findNearestCliffTop(x, z);
    }
    if (id === 'gondola' && !data.upperPoint) {
      data.upperPoint = this.findGondolaUpperStation(x, z);
    }

    const built = this.createBuildingMesh(data);
    this.instances.push({ data, mesh: built.group, animate: built.animate });
    this.group.add(built.group);

    this.recalculateAllScenicScores();
    return data;
  }

  private findNearestCliffTop(x: number, z: number): [number, number, number] {
    let bestX = x;
    let bestY = this.terrain.getTerrainHeight(x, z) + 12;
    let bestZ = z;
    let bestGain = 0;

    const baseY = this.terrain.getTerrainHeight(x, z);
    for (let r = 8; r <= 34; r += 4) {
      for (let a = 0; a < Math.PI * 2; a += Math.PI / 6) {
        const tx = x + Math.cos(a) * r;
        const tz = z + Math.sin(a) * r;
        const ty = this.terrain.getTerrainHeight(tx, tz);
        const gain = ty - baseY;
        if (gain > bestGain && gain >= 8) {
          bestGain = gain;
          bestX = tx;
          bestY = ty;
          bestZ = tz;
        }
      }
    }
    return [bestX, bestY, bestZ];
  }

  private findGondolaUpperStation(x: number, z: number): [number, number, number] {
    const baseY = this.terrain.getTerrainHeight(x, z);
    let bestScore = -999;
    let best: [number, number, number] = [x, baseY + 18, z - 45];

    for (let dist = 38; dist <= 78; dist += 10) {
      for (let a = 0; a < Math.PI * 2; a += Math.PI / 8) {
        const tx = x + Math.cos(a) * dist;
        const tz = z + Math.sin(a) * dist;
        if (Math.abs(tx) > 142 || Math.abs(tz) > 142) continue;
        if (this.terrain.isWaterAt(tx, tz)) continue;
        const ty = this.terrain.getTerrainHeight(tx, tz);
        const gain = ty - baseY;
        if (gain > bestScore) {
          bestScore = gain;
          best = [tx, ty, tz];
        }
      }
    }
    return best;
  }

  recalculateAllScenicScores(): void {
    const all = this.getPlaced();
    for (const inst of this.instances) {
      if (inst.data.type === 'viewpoint') {
        inst.data.scenicScore = this.computeScenicScore(inst.data.x, inst.data.z, all);
      }
    }
  }

  private computeScenicScore(x: number, z: number, all: PlacedBuilding[]): number {
    let score = 38;
    const y = this.terrain.getTerrainHeight(x, z);
    score += Math.min(24, Math.max(0, (y - 10) * 0.75));

    for (const lm of this.terrain.landmarks) {
      const d = Math.hypot(lm.x - x, lm.z - z);
      if (d < 65) {
        score += Math.round((1 - d / 65) * 26);
      }
    }

    for (const b of all) {
      const d = Math.hypot(b.x - x, b.z - z);
      if (b.type === 'casino' && d < 80) score -= 32;
      else if (b.type === 'billboard' && d < 65) score -= 22;
      else if ((b.type === 'parking' || b.type === 'skywalk') && d < 60) score -= 14;
    }

    return Math.max(5, Math.min(100, Math.round(score)));
  }

  private makeTextCanvas(
    lines: string[],
    bg: string,
    fg: string,
    border: string,
    w = 256,
    h = 128
  ): THREE.CanvasTexture {
    const canvas = document.createElement('canvas');
    canvas.width = w;
    canvas.height = h;
    const ctx = canvas.getContext('2d')!;
    ctx.fillStyle = bg;
    ctx.fillRect(0, 0, w, h);
    ctx.strokeStyle = border;
    ctx.lineWidth = 8;
    ctx.strokeRect(6, 6, w - 12, h - 12);

    ctx.fillStyle = fg;
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    lines.forEach((line, i) => {
      ctx.font = i === 0 ? 'bold 28px system-ui, sans-serif' : 'bold 20px system-ui, sans-serif';
      const ly = (h / (lines.length + 1)) * (i + 1);
      ctx.fillText(line, w / 2, ly);
    });

    const tex = new THREE.CanvasTexture(canvas);
    tex.needsUpdate = true;
    return tex;
  }

  private createBuildingMesh(data: PlacedBuilding): {
    group: THREE.Group;
    animate?: (dt: number, elapsed: number, isNight: boolean) => void;
  } {
    const g = new THREE.Group();
    g.position.set(data.x, data.y, data.z);
    g.rotation.y = data.rotation;

    const woodMat = new THREE.MeshStandardMaterial({ color: '#7c5333', roughness: 0.88 });
    const darkWoodMat = new THREE.MeshStandardMaterial({ color: '#4d331f', roughness: 0.9 });
    const stoneMat = new THREE.MeshStandardMaterial({ color: '#787d85', roughness: 0.92, flatShading: true });

    if (data.type === 'trailhead') {
      for (const sx of [-1.7, 1.7]) {
        const post = new THREE.Mesh(new THREE.CylinderGeometry(0.18, 0.22, 3.6, 12), woodMat);
        post.position.set(sx, 1.8, 0);
        post.castShadow = true;
        g.add(post);
      }
      const beam = new THREE.Mesh(new THREE.BoxGeometry(4.4, 0.42, 0.42), woodMat);
      beam.position.set(0, 3.55, 0);
      beam.castShadow = true;
      g.add(beam);

      const signTex = this.makeTextCanvas(['TRAILHEAD', 'WELCOME HIKERS'], '#3b2818', '#fef3c7', '#a16207');
      const board = new THREE.Mesh(
        new THREE.BoxGeometry(2.4, 1.0, 0.14),
        new THREE.MeshStandardMaterial({ map: signTex, roughness: 0.7 })
      );
      board.position.set(0, 4.15, 0);
      g.add(board);

      const kiosk = new THREE.Mesh(new THREE.BoxGeometry(1.5, 1.6, 0.15), darkWoodMat);
      kiosk.position.set(2.3, 1.1, 0.8);
      kiosk.rotation.y = -0.35;
      g.add(kiosk);
      return { group: g };
    }

    if (data.type === 'bridge') {
      const deck = new THREE.Mesh(new THREE.BoxGeometry(3.0, 0.35, 9.6), woodMat);
      deck.position.set(0, 0.95, 0);
      deck.castShadow = true;
      deck.receiveShadow = true;
      g.add(deck);

      for (const sx of [-1.35, 1.35]) {
        const rail = new THREE.Mesh(new THREE.BoxGeometry(0.16, 0.16, 9.6), darkWoodMat);
        rail.position.set(sx, 1.75, 0);
        g.add(rail);
        for (const pz of [-4.2, -1.4, 1.4, 4.2]) {
          const post = new THREE.Mesh(new THREE.CylinderGeometry(0.1, 0.12, 1.9, 10), darkWoodMat);
          post.position.set(sx, 0.95, pz);
          g.add(post);
        }
      }
      return { group: g };
    }

    if (data.type === 'viewpoint') {
      const deck = new THREE.Mesh(new THREE.BoxGeometry(4.6, 0.3, 4.6), woodMat);
      deck.position.y = 1.25;
      deck.castShadow = true;
      deck.receiveShadow = true;
      g.add(deck);

      for (const [px, pz] of [
        [-2.0, -2.0],
        [2.0, -2.0],
        [-2.0, 2.0],
        [2.0, 2.0]
      ]) {
        const leg = new THREE.Mesh(new THREE.CylinderGeometry(0.12, 0.15, 2.2, 10), darkWoodMat);
        leg.position.set(px, 0.3, pz);
        g.add(leg);
      }

      const bench = new THREE.Mesh(new THREE.BoxGeometry(1.8, 0.45, 0.6), darkWoodMat);
      bench.position.set(-0.9, 1.65, 1.1);
      g.add(bench);

      const scopeStand = new THREE.Mesh(
        new THREE.CylinderGeometry(0.08, 0.12, 1.1, 8),
        new THREE.MeshStandardMaterial({ color: '#ca8a04', metalness: 0.7, roughness: 0.25 })
      );
      scopeStand.position.set(1.1, 1.9, -1.3);
      const scopeTube = new THREE.Mesh(
        new THREE.CylinderGeometry(0.08, 0.11, 0.75, 8),
        new THREE.MeshStandardMaterial({ color: '#eab308', metalness: 0.75, roughness: 0.2 })
      );
      scopeTube.position.set(1.1, 2.45, -1.35);
      scopeTube.rotation.x = Math.PI / 2 - 0.22;
      g.add(scopeStand, scopeTube);
      return { group: g };
    }

    if (data.type === 'crag') {
      const pad1 = new THREE.Mesh(
        new THREE.BoxGeometry(1.6, 0.28, 1.2),
        new THREE.MeshStandardMaterial({ color: '#ea580c', roughness: 0.85 })
      );
      pad1.position.set(-0.8, 0.18, 0.6);
      const pad2 = new THREE.Mesh(
        new THREE.BoxGeometry(1.4, 0.28, 1.2),
        new THREE.MeshStandardMaterial({ color: '#0284c7', roughness: 0.85 })
      );
      pad2.position.set(0.9, 0.18, 0.2);
      const rack = new THREE.Mesh(new THREE.BoxGeometry(2.1, 1.4, 0.22), woodMat);
      rack.position.set(0, 0.7, -1.2);
      g.add(pad1, pad2, rack);

      // Visible climbing rope to cliff anchor in world space
      if (data.cliffAnchor) {
        const localTarget = new THREE.Vector3(
          data.cliffAnchor[0] - data.x,
          data.cliffAnchor[1] - data.y,
          data.cliffAnchor[2] - data.z
        );
        localTarget.applyAxisAngle(new THREE.Vector3(0, 1, 0), -data.rotation);
        const mid = localTarget.clone().multiplyScalar(0.5);
        mid.y += 2.2;
        const ropeCurve = new THREE.CatmullRomCurve3([new THREE.Vector3(0, 0.6, 0), mid, localTarget]);
        const rope = new THREE.Mesh(
          new THREE.TubeGeometry(ropeCurve, 16, 0.08, 6, false),
          new THREE.MeshStandardMaterial({ color: '#facc15', emissive: '#ca8a04', emissiveIntensity: 0.25 })
        );
        const anchor = new THREE.Mesh(
          new THREE.SphereGeometry(0.32, 8, 8),
          new THREE.MeshStandardMaterial({ color: '#ef4444', emissive: '#ef4444', emissiveIntensity: 0.4 })
        );
        anchor.position.copy(localTarget);
        g.add(rope, anchor);
      }
      return { group: g };
    }

    if (data.type === 'hut') {
      const foundation = new THREE.Mesh(new THREE.BoxGeometry(5.6, 1.1, 6.2), stoneMat);
      foundation.position.y = 0.55;
      foundation.castShadow = true;
      foundation.receiveShadow = true;
      g.add(foundation);

      const roof = new THREE.Mesh(
        new THREE.ConeGeometry(4.4, 4.6, 4),
        new THREE.MeshStandardMaterial({ color: '#6b3e26', roughness: 0.85, flatShading: true })
      );
      roof.position.y = 3.2;
      roof.rotation.y = Math.PI / 4;
      roof.castShadow = true;
      g.add(roof);

      const chimney = new THREE.Mesh(new THREE.BoxGeometry(0.7, 2.2, 0.7), stoneMat);
      chimney.position.set(1.4, 4.4, -1.2);
      g.add(chimney);

      const winMat = new THREE.MeshStandardMaterial({
        color: '#fef08a',
        emissive: '#f59e0b',
        emissiveIntensity: 0.9
      });
      const win = new THREE.Mesh(new THREE.BoxGeometry(1.4, 1.1, 0.2), winMat);
      win.position.set(0, 1.75, 2.3);
      g.add(win);

      const lamp = new THREE.PointLight('#fbbf24', 2.2, 16);
      lamp.position.set(0, 2.2, 3.2);
      g.add(lamp);

      return {
        group: g,
        animate: (_, __, isNight) => {
          winMat.emissiveIntensity = isNight ? 2.4 : 0.45;
          lamp.intensity = isNight ? 5.0 : 0.6;
        }
      };
    }

    if (data.type === 'casino') {
      const podium = new THREE.Mesh(
        new THREE.BoxGeometry(12.5, 4.2, 10.5),
        new THREE.MeshStandardMaterial({ color: '#2e1065', roughness: 0.4, metalness: 0.3 })
      );
      podium.position.y = 2.1;
      podium.castShadow = true;
      g.add(podium);

      const tower = new THREE.Mesh(
        new THREE.BoxGeometry(7.8, 12.5, 6.2),
        new THREE.MeshStandardMaterial({ color: '#4c1d95', roughness: 0.3, metalness: 0.4 })
      );
      tower.position.set(0, 10.2, -1.0);
      tower.castShadow = true;
      g.add(tower);

      const trimMat = new THREE.MeshStandardMaterial({
        color: '#f43f5e',
        emissive: '#ec4899',
        emissiveIntensity: 1.8
      });
      const cyanTrim = new THREE.MeshStandardMaterial({
        color: '#22d3ee',
        emissive: '#06b6d4',
        emissiveIntensity: 1.7
      });

      const crown = new THREE.Mesh(new THREE.BoxGeometry(8.4, 0.7, 6.8), trimMat);
      crown.position.set(0, 16.6, -1.0);
      const midBand = new THREE.Mesh(new THREE.BoxGeometry(12.9, 0.5, 10.9), cyanTrim);
      midBand.position.set(0, 4.2, 0);
      g.add(crown, midBand);

      const signTex = this.makeTextCanvas(['MT. VEGAS', 'CASINO & BUFFET'], '#1e0b36', '#fde047', '#ec4899', 512, 160);
      const signMat = new THREE.MeshStandardMaterial({
        map: signTex,
        emissiveMap: signTex,
        emissive: new THREE.Color('#ffffff'),
        emissiveIntensity: 1.15
      });
      const marquee = new THREE.Mesh(new THREE.BoxGeometry(9.6, 3.0, 0.4), signMat);
      marquee.position.set(0, 6.4, 5.4);
      g.add(marquee);

      // Fake Neon Palm Trees
      for (const sx of [-5.2, 5.2]) {
        const trunk = new THREE.Mesh(
          new THREE.CylinderGeometry(0.22, 0.34, 4.5, 6),
          new THREE.MeshStandardMaterial({ color: '#a16207' })
        );
        trunk.position.set(sx, 2.25, 5.9);
        const fronds = new THREE.Mesh(new THREE.ConeGeometry(1.8, 1.2, 6), cyanTrim);
        fronds.position.set(sx, 4.6, 5.9);
        g.add(trunk, fronds);
      }

      // Rotating Sky Searchlights
      const beamMat = new THREE.MeshBasicMaterial({
        color: '#fde047',
        transparent: true,
        opacity: 0.2,
        depthWrite: false,
        side: THREE.DoubleSide
      });
      const beamGeo = new THREE.ConeGeometry(4.2, 42, 12, 1, true);
      beamGeo.translate(0, 21, 0);
      const beam1 = new THREE.Mesh(beamGeo, beamMat);
      beam1.position.set(-2.5, 16.8, -1.0);
      const beam2 = new THREE.Mesh(beamGeo, beamMat);
      beam2.position.set(2.5, 16.8, -1.0);
      g.add(beam1, beam2);

      const glow = new THREE.PointLight('#ec4899', 6, 48);
      glow.position.set(0, 7.5, 6.5);
      g.add(glow);

      return {
        group: g,
        animate: (_, elapsed, isNight) => {
          const pulse = 1.2 + Math.sin(elapsed * 6) * 0.55;
          trimMat.emissiveIntensity = pulse;
          cyanTrim.emissiveIntensity = 1.2 + Math.cos(elapsed * 5) * 0.5;
          beam1.rotation.z = Math.sin(elapsed * 1.1) * 0.45;
          beam1.rotation.x = Math.cos(elapsed * 0.7) * 0.25;
          beam2.rotation.z = -Math.sin(elapsed * 1.1) * 0.45;
          beam2.rotation.x = -Math.cos(elapsed * 0.7) * 0.25;
          beamMat.opacity = isNight ? 0.32 : 0.08;
          glow.intensity = isNight ? 10 : 3;
        }
      };
    }

    if (data.type === 'billboard') {
      for (const sx of [-2.0, 2.0]) {
        const leg = new THREE.Mesh(
          new THREE.CylinderGeometry(0.16, 0.22, 6.2, 6),
          new THREE.MeshStandardMaterial({ color: '#475569', metalness: 0.6 })
        );
        leg.position.set(sx, 3.1, 0);
        leg.castShadow = true;
        g.add(leg);
      }

      const adTex1 = this.makeTextCanvas(['ALL-YOU-CAN-EAT', 'BUFFET $9.99!'], '#701a75', '#fef08a', '#22d3ee', 512, 220);
      const adTex2 = this.makeTextCanvas(['SLOTS OPEN 24/7', 'NO HIKING NEEDED!'], '#0f172a', '#f472b6', '#facc15', 512, 220);
      const faceMat = new THREE.MeshStandardMaterial({
        map: adTex1,
        emissiveMap: adTex1,
        emissive: new THREE.Color('#ffffff'),
        emissiveIntensity: 1.0
      });
      const panel = new THREE.Mesh(new THREE.BoxGeometry(6.4, 3.0, 0.35), faceMat);
      panel.position.set(0, 6.6, 0);
      panel.castShadow = true;
      g.add(panel);

      return {
        group: g,
        animate: (_, elapsed, isNight) => {
          const useSecond = Math.floor(elapsed * 0.45) % 2 === 1;
          const tex = useSecond ? adTex2 : adTex1;
          if (faceMat.map !== tex) {
            faceMat.map = tex;
            faceMat.emissiveMap = tex;
            faceMat.needsUpdate = true;
          }
          faceMat.emissiveIntensity = isNight ? 1.65 : 0.85;
        }
      };
    }

    if (data.type === 'parking') {
      const concrete = new THREE.MeshStandardMaterial({ color: '#64748b', roughness: 0.9 });
      for (let tier = 0; tier < 3; tier++) {
        const slab = new THREE.Mesh(new THREE.BoxGeometry(11.5, 0.5, 9.2), concrete);
        slab.position.y = 0.4 + tier * 2.7;
        slab.castShadow = true;
        slab.receiveShadow = true;
        g.add(slab);
      }
      for (const px of [-5.2, 5.2]) {
        for (const pz of [-4.0, 4.0]) {
          const col = new THREE.Mesh(new THREE.BoxGeometry(0.5, 6.0, 0.5), concrete);
          col.position.set(px, 3.0, pz);
          g.add(col);
        }
      }

      // Tiny colorful parked cars
      const carCols = ['#ef4444', '#3b82f6', '#eab308', '#ec4899'];
      for (let i = 0; i < 4; i++) {
        const car = new THREE.Mesh(
          new THREE.BoxGeometry(1.3, 0.65, 2.2),
          new THREE.MeshStandardMaterial({ color: carCols[i] })
        );
        car.position.set(-3.4 + i * 2.2, 3.65, 0);
        g.add(car);
      }

      // Helipad H on top
      const pad = new THREE.Mesh(
        new THREE.CylinderGeometry(3.2, 3.2, 0.14, 18),
        new THREE.MeshStandardMaterial({ color: '#1e293b' })
      );
      pad.position.set(0, 6.1, 0);
      g.add(pad);

      // Animated Tour Helicopter circling above
      const heli = new THREE.Group();
      const body = new THREE.Mesh(
        new THREE.BoxGeometry(1.1, 0.9, 2.5),
        new THREE.MeshStandardMaterial({ color: '#f43f5e', emissive: '#be123c', emissiveIntensity: 0.35 })
      );
      const tail = new THREE.Mesh(
        new THREE.BoxGeometry(0.25, 0.25, 1.8),
        new THREE.MeshStandardMaterial({ color: '#facc15' })
      );
      tail.position.z = -1.9;
      const rotor = new THREE.Mesh(
        new THREE.BoxGeometry(3.8, 0.08, 0.25),
        new THREE.MeshStandardMaterial({ color: '#e2e8f0' })
      );
      rotor.position.y = 0.62;
      heli.add(body, tail, rotor);
      g.add(heli);

      return {
        group: g,
        animate: (dt, elapsed) => {
          rotor.rotation.y += dt * 24;
          const a = elapsed * 0.55;
          const r = 18;
          heli.position.set(Math.cos(a) * r, 22 + Math.sin(elapsed * 1.4) * 1.5, Math.sin(a) * r);
          heli.rotation.y = -a;
        }
      };
    }

    if (data.type === 'gondola') {
      const steel = new THREE.MeshStandardMaterial({ color: '#334155', metalness: 0.65, roughness: 0.35 });
      const neon = new THREE.MeshStandardMaterial({ color: '#f472b6', emissive: '#ec4899', emissiveIntensity: 1.4 });

      const base = new THREE.Mesh(new THREE.BoxGeometry(5.2, 3.6, 5.2), steel);
      base.position.y = 1.8;
      base.castShadow = true;
      const baseRoof = new THREE.Mesh(new THREE.BoxGeometry(5.6, 0.4, 5.6), neon);
      baseRoof.position.y = 3.8;
      g.add(base, baseRoof);

      const upper = data.upperPoint ?? [data.x, data.y + 18, data.z - 45];
      const localUpper = new THREE.Vector3(upper[0] - data.x, upper[1] - data.y, upper[2] - data.z);
      localUpper.applyAxisAngle(new THREE.Vector3(0, 1, 0), -data.rotation);

      const topTower = new THREE.Mesh(new THREE.BoxGeometry(3.6, 5.5, 3.6), steel);
      topTower.position.set(localUpper.x, localUpper.y + 2.75, localUpper.z);
      topTower.castShadow = true;
      const topRoof = new THREE.Mesh(new THREE.BoxGeometry(4.0, 0.35, 4.0), neon);
      topRoof.position.set(localUpper.x, localUpper.y + 5.6, localUpper.z);
      g.add(topTower, topRoof);

      const pStart = new THREE.Vector3(0, 4.8, 0);
      const pEnd = new THREE.Vector3(localUpper.x, localUpper.y + 5.2, localUpper.z);
      const cableCurve = new THREE.LineCurve3(pStart, pEnd);
      const cable = new THREE.Mesh(
        new THREE.TubeGeometry(cableCurve, 12, 0.09, 6, false),
        new THREE.MeshStandardMaterial({ color: '#94a3b8', metalness: 0.8 })
      );
      g.add(cable);

      const cabins: THREE.Group[] = [];
      for (let i = 0; i < 3; i++) {
        const cab = new THREE.Group();
        const box = new THREE.Mesh(
          new THREE.BoxGeometry(1.5, 1.5, 1.5),
          new THREE.MeshStandardMaterial({
            color: i % 2 === 0 ? '#06b6d4' : '#ec4899',
            emissive: i % 2 === 0 ? '#06b6d4' : '#ec4899',
            emissiveIntensity: 0.9
          })
        );
        box.position.y = -1.1;
        const arm = new THREE.Mesh(new THREE.CylinderGeometry(0.06, 0.06, 1.0, 5), steel);
        arm.position.y = -0.35;
        cab.add(box, arm);
        g.add(cab);
        cabins.push(cab);
      }

      return {
        group: g,
        animate: (_, elapsed) => {
          cabins.forEach((cab, idx) => {
            const raw = (elapsed * 0.14 + idx / cabins.length) % 2;
            const t = raw <= 1 ? raw : 2 - raw;
            cab.position.lerpVectors(pStart, pEnd, t);
          });
        }
      };
    }

    // Neon Waterfall Skywalk
    const steelMat = new THREE.MeshStandardMaterial({ color: '#1e293b', metalness: 0.7, roughness: 0.3 });
    const glassMat = new THREE.MeshPhysicalMaterial({
      color: '#67e8f9',
      transparent: true,
      opacity: 0.55,
      roughness: 0.1
    });
    const ledMat = new THREE.MeshStandardMaterial({
      color: '#f472b6',
      emissive: '#ec4899',
      emissiveIntensity: 1.8
    });

    const anchorBase = new THREE.Mesh(new THREE.BoxGeometry(4.2, 2.2, 4.2), steelMat);
    anchorBase.position.y = 1.1;
    const deck = new THREE.Mesh(new THREE.BoxGeometry(4.0, 0.28, 10.5), glassMat);
    deck.position.set(0, 2.3, -4.5);
    const edgeGlow = new THREE.Mesh(new THREE.BoxGeometry(4.2, 0.25, 10.7), ledMat);
    edgeGlow.position.set(0, 2.1, -4.5);
    const flood = new THREE.PointLight('#22d3ee', 5, 34);
    flood.position.set(0, 2.6, -8.5);
    g.add(anchorBase, deck, edgeGlow, flood);

    return {
      group: g,
      animate: (_, elapsed, isNight) => {
        ledMat.emissiveIntensity = 1.3 + Math.sin(elapsed * 4.5) * 0.65;
        flood.intensity = isNight ? 9.5 : 3.2;
      }
    };
  }

  demolishNear(x: number, z: number, radius = 9): PlacedBuilding | null {
    let bestIdx = -1;
    let bestDist = radius;
    this.instances.forEach((inst, idx) => {
      const d = Math.hypot(inst.data.x - x, inst.data.z - z);
      if (d < bestDist) {
        bestDist = d;
        bestIdx = idx;
      }
    });
    if (bestIdx === -1) return null;

    const [removed] = this.instances.splice(bestIdx, 1);
    this.group.remove(removed.mesh);
    this.nature.restoreNatureForReason(removed.data.id);
    this.recalculateAllScenicScores();
    return removed.data;
  }

  setDay0Peek(enabled: boolean): void {
    this.group.visible = !enabled;
  }

  update(dt: number, elapsed: number, isNight: boolean): void {
    for (const inst of this.instances) {
      inst.animate?.(dt, elapsed, isNight);
    }
  }

  clearAll(): void {
    for (const inst of this.instances) {
      this.group.remove(inst.mesh);
    }
    this.instances.length = 0;
  }

  exportData(): PlacedBuilding[] {
    return this.instances.map((i) => ({ ...i.data }));
  }

  importData(buildings: PlacedBuilding[]): void {
    this.clearAll();
    for (const b of buildings) {
      this.placeBuilding(b.type, b.x, b.z, b.rotation, b);
    }
    this.nextId = Math.max(this.nextId, buildings.length + 10);
  }
}
