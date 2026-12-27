import * as THREE from 'three';
import { TerrainSystem, WATER_Y } from './terrain';

interface PropRecord {
  x: number;
  z: number;
  baseMatrix: THREE.Matrix4;
  clearedBy: Set<string>;
}

interface PropLayer {
  meshes: THREE.InstancedMesh[];
  records: PropRecord[];
}

function seededRandom(seed: number): () => number {
  let s = seed >>> 0;
  return () => {
    s = (s * 1664525 + 1013904223) >>> 0;
    return s / 4294967296;
  };
}

function mergeNonIndexedGeometries(geos: THREE.BufferGeometry[]): THREE.BufferGeometry {
  const nonIndexed = geos.map((g) => (g.index ? g.toNonIndexed() : g));
  let totalVerts = 0;
  for (const g of nonIndexed) {
    totalVerts += g.attributes.position.count;
  }

  const pos = new Float32Array(totalVerts * 3);
  const norm = new Float32Array(totalVerts * 3);
  let offset = 0;

  for (const g of nonIndexed) {
    g.computeVertexNormals();
    const p = g.attributes.position as THREE.BufferAttribute;
    const n = g.attributes.normal as THREE.BufferAttribute;
    pos.set(p.array as Float32Array, offset * 3);
    norm.set(n.array as Float32Array, offset * 3);
    offset += p.count;
  }

  const merged = new THREE.BufferGeometry();
  merged.setAttribute('position', new THREE.BufferAttribute(pos, 3));
  merged.setAttribute('normal', new THREE.BufferAttribute(norm, 3));
  return merged;
}

function sculptGraniteGeometry(detail = 3, seedOffset = 0): THREE.BufferGeometry {
  const geo = new THREE.IcosahedronGeometry(1.0, detail);
  const pos = geo.attributes.position as THREE.BufferAttribute;
  const v = new THREE.Vector3();

  for (let i = 0; i < pos.count; i++) {
    v.fromBufferAttribute(pos, i);
    const nx = v.x;
    const ny = v.y;
    const nz = v.z;

    // Multi-frequency angular cleavage planes + granite ridges
    const strata = Math.abs(Math.sin((ny * 2.7 + nx * 0.9) + seedOffset)) * 0.16;
    const ridge1 = 1 - Math.abs(Math.sin(nx * 2.4 + nz * 1.9 + seedOffset));
    const ridge2 = 1 - Math.abs(Math.cos(nz * 3.3 - ny * 2.2 + seedOffset * 1.7));
    const disp = 0.78 + ridge1 * 0.22 + ridge2 * 0.14 - strata;
    v.multiplyScalar(disp);
    // Flatten bottom slightly so boulders sit naturally in ground
    if (v.y < -0.35) v.y *= 0.68;
    pos.setXYZ(i, v.x, v.y, v.z);
  }
  geo.computeVertexNormals();
  return geo;
}

export class NatureSystem {
  readonly group = new THREE.Group();
  private readonly layers: PropLayer[] = [];
  private day0Peek = false;

  constructor(terrain: TerrainSystem, animalCorridorPoints: Array<Array<[number, number]>>) {
    const rand = seededRandom(42077);

    const isNearAnimalCorridor = (x: number, z: number): boolean => {
      for (const poly of animalCorridorPoints) {
        for (let i = 0; i < poly.length; i++) {
          const [px, pz] = poly[i];
          if (Math.hypot(x - px, z - pz) < 3.4) return true;
        }
      }
      return false;
    };

    const isClearZone = (x: number, z: number): boolean => {
      // Spawn meadow & central lake shore vista
      if (Math.hypot(x - 18, z - 92) < 14) return true;
      if (Math.hypot(x, z - 60) < 7.5) return true;
      return false;
    };

    // 1. High-Poly Multi-Whorl Alpine Spruces (~1,350)
    const pinePlacements: Array<{ x: number; y: number; z: number; s: number; rot: number }> = [];
    for (let attempt = 0; attempt < 7200 && pinePlacements.length < 1350; attempt++) {
      const x = (rand() - 0.5) * 294;
      const z = (rand() - 0.5) * 294;
      if (isClearZone(x, z) || isNearAnimalCorridor(x, z)) continue;
      const y = terrain.getTerrainHeight(x, z);
      if (y < WATER_Y + 2.0 || y > 36.5) continue;
      if (terrain.getTerrainSlopeDeg(x, z) > 29) continue;
      if (
        terrain.isWaterAt(x, z) ||
        terrain.isWaterAt(x + 2.5, z) ||
        terrain.isWaterAt(x - 2.5, z) ||
        terrain.isWaterAt(x, z + 2.5) ||
        terrain.isWaterAt(x, z - 2.5)
      ) {
        continue;
      }

      pinePlacements.push({
        x,
        y,
        z,
        s: 0.72 + rand() * 0.78,
        rot: rand() * Math.PI * 2
      });
    }
    this.buildSpruceLayer(pinePlacements);

    // 2. High-Poly Organic Birches & Golden Larches (~300)
    const birchPlacements: Array<{ x: number; y: number; z: number; s: number; rot: number }> = [];
    for (let attempt = 0; attempt < 2800 && birchPlacements.length < 300; attempt++) {
      const x = (rand() - 0.5) * 276;
      const z = (rand() - 0.5) * 276;
      if (isClearZone(x, z) || isNearAnimalCorridor(x, z)) continue;
      const y = terrain.getTerrainHeight(x, z);
      if (y < WATER_Y + 1.8 || y > 28) continue;
      if (terrain.getTerrainSlopeDeg(x, z) > 23) continue;
      if (terrain.isWaterAt(x, z)) continue;

      birchPlacements.push({
        x,
        y,
        z,
        s: 0.78 + rand() * 0.58,
        rot: rand() * Math.PI * 2
      });
    }
    this.buildBirchLayer(birchPlacements);

    // 3. High-Poly Fractured Granite Boulders (~400) grounded cleanly by slope
    const rockPlacements: Array<{ x: number; y: number; z: number; sx: number; sy: number; sz: number; rot: number }> = [];
    for (let attempt = 0; attempt < 3600 && rockPlacements.length < 400; attempt++) {
      const x = (rand() - 0.5) * 294;
      const z = (rand() - 0.5) * 294;
      if (Math.hypot(x - 18, z - 92) < 12) continue;
      const y = terrain.getTerrainHeight(x, z);
      if (y < WATER_Y + 0.3 || y > 58) continue;
      if (terrain.isWaterAt(x, z)) continue;
      const slope = terrain.getTerrainSlopeDeg(x, z);
      if (slope > 33) continue;

      const s = 0.6 + rand() * 1.35;
      const sink = s * (0.42 + (slope / 45) * 0.55);
      rockPlacements.push({
        x,
        y: y - sink,
        z,
        sx: s * (0.85 + rand() * 0.5),
        sy: s * (0.65 + rand() * 0.45),
        sz: s * (0.85 + rand() * 0.5),
        rot: rand() * Math.PI * 2
      });
    }
    this.buildRockLayer(rockPlacements);

    // 4. Sculpted Hero Granite Buttress & Gorge Outcrops (~52) embedded deep into cliff rock
    const cliffOutcrops: Array<{ x: number; y: number; z: number; sx: number; sy: number; sz: number; rot: number }> = [];
    for (let attempt = 0; attempt < 950 && cliffOutcrops.length < 52; attempt++) {
      const inGorge = attempt % 3 === 0;
      const x = inGorge ? (rand() > 0.5 ? 1 : -1) * (12 + rand() * 14) : -58 + rand() * 22;
      const z = inGorge ? -42 + rand() * 20 : -28 + rand() * 24;
      const y = terrain.getTerrainHeight(x, z);
      if (y < WATER_Y + 2.5) continue;
      const slope = terrain.getTerrainSlopeDeg(x, z);
      if (slope < 22 || slope > 46) continue;

      const s = 1.8 + rand() * 2.1;
      cliffOutcrops.push({
        x,
        y: y - s * 0.68,
        z,
        sx: s * (0.9 + rand() * 0.45),
        sy: s * (1.0 + rand() * 0.55),
        sz: s * (0.9 + rand() * 0.45),
        rot: rand() * Math.PI * 2
      });
    }
    this.buildHeroOutcropLayer(cliffOutcrops);

    // 5. Meadow Grass Tufts & Alpine Wildflowers (~750)
    const floraPlacements: Array<{ x: number; y: number; z: number; s: number; rot: number; color: THREE.Color }> = [];
    const floraPalette = [
      new THREE.Color('#4f8f3b'),
      new THREE.Color('#63a344'),
      new THREE.Color('#7db54d'),
      new THREE.Color('#eab308'),
      new THREE.Color('#f472b6'),
      new THREE.Color('#c4b5fd')
    ];
    for (let attempt = 0; attempt < 4200 && floraPlacements.length < 750; attempt++) {
      const x = (rand() - 0.5) * 246;
      const z = (rand() - 0.5) * 246;
      const y = terrain.getTerrainHeight(x, z);
      if (y < WATER_Y + 1.0 || y > 26) continue;
      if (terrain.getTerrainSlopeDeg(x, z) > 20) continue;
      if (terrain.isWaterAt(x, z)) continue;

      const isFlower = rand() < 0.34;
      const col = isFlower
        ? floraPalette[3 + Math.floor(rand() * 3)]
        : floraPalette[Math.floor(rand() * 3)];
      floraPlacements.push({
        x,
        y,
        z,
        s: isFlower ? 0.65 + rand() * 0.5 : 0.85 + rand() * 0.65,
        rot: rand() * Math.PI * 2,
        color: col
      });
    }
    this.buildFloraLayer(floraPlacements);
  }

  private buildSpruceLayer(items: Array<{ x: number; y: number; z: number; s: number; rot: number }>): void {
    const count = items.length;
    if (count === 0) return;

    const trunkGeo = new THREE.CylinderGeometry(0.14, 0.38, 3.0, 10);
    trunkGeo.translate(0, 1.45, 0);
    const trunkMat = new THREE.MeshStandardMaterial({ color: '#4f331e', roughness: 0.94 });

    // 5 scalloped drooping spruce whorls merged into a single smooth high-poly geometry
    const whorls: THREE.BufferGeometry[] = [];
    const specs = [
      { r: 2.05, h: 2.6, y: 2.8, segs: 14 },
      { r: 1.72, h: 2.4, y: 4.1, segs: 14 },
      { r: 1.38, h: 2.2, y: 5.3, segs: 12 },
      { r: 1.02, h: 1.9, y: 6.4, segs: 12 },
      { r: 0.64, h: 1.65, y: 7.45, segs: 10 }
    ];

    specs.forEach((sp, wIdx) => {
      const cone = new THREE.ConeGeometry(sp.r, sp.h, sp.segs, 3, false);
      const pos = cone.attributes.position as THREE.BufferAttribute;
      for (let i = 0; i < pos.count; i++) {
        const vx = pos.getX(i);
        const vy = pos.getY(i);
        const vz = pos.getZ(i);
        const r = Math.hypot(vx, vz);
        if (r > 0.08) {
          const ang = Math.atan2(vz, vx);
          const scallops = Math.sin(ang * 7 + wIdx * 1.3) * 0.14 + Math.cos(ang * 4 - wIdx) * 0.08;
          const droop = -Math.pow(r / sp.r, 1.5) * 0.28;
          const scale = 1 + scallops;
          pos.setXYZ(i, vx * scale, vy + droop, vz * scale);
        }
      }
      cone.translate(0, sp.y, 0);
      whorls.push(cone);
    });

    const foliageGeo = mergeNonIndexedGeometries(whorls);
    const leafMat = new THREE.MeshStandardMaterial({
      color: '#255c39',
      roughness: 0.86,
      metalness: 0.02,
      flatShading: false
    });

    const trunkMesh = new THREE.InstancedMesh(trunkGeo, trunkMat, count);
    const foliageMesh = new THREE.InstancedMesh(foliageGeo, leafMat, count);
    trunkMesh.castShadow = true;
    trunkMesh.receiveShadow = true;
    foliageMesh.castShadow = true;
    foliageMesh.receiveShadow = true;
    this.group.add(trunkMesh, foliageMesh);

    const records: PropRecord[] = [];
    const dummy = new THREE.Object3D();
    const tint = new THREE.Color();

    items.forEach((it, idx) => {
      dummy.position.set(it.x, it.y - 0.15, it.z);
      dummy.rotation.set(0, it.rot, 0);
      dummy.scale.setScalar(it.s);
      dummy.updateMatrix();

      trunkMesh.setMatrixAt(idx, dummy.matrix);
      foliageMesh.setMatrixAt(idx, dummy.matrix);

      const shade = 0.8 + ((idx * 37) % 100) / 310;
      const blueShift = idx % 4 === 0 ? 0.06 : 0;
      tint.setRGB(shade * 0.9, shade * 1.04, shade * (0.94 + blueShift));
      foliageMesh.setColorAt(idx, tint);

      records.push({
        x: it.x,
        z: it.z,
        baseMatrix: dummy.matrix.clone(),
        clearedBy: new Set()
      });
    });

    this.layers.push({ meshes: [trunkMesh, foliageMesh], records });
  }

  private buildBirchLayer(items: Array<{ x: number; y: number; z: number; s: number; rot: number }>): void {
    const count = items.length;
    if (count === 0) return;

    const trunkGeo = new THREE.CylinderGeometry(0.1, 0.24, 3.5, 10);
    trunkGeo.translate(0, 1.75, 0);
    const trunkMat = new THREE.MeshStandardMaterial({ color: '#ddd8ce', roughness: 0.88 });

    // Multi-lobe organic crown
    const lobes: THREE.BufferGeometry[] = [];
    const lobeSpecs = [
      { r: 1.35, x: 0, y: 4.3, z: 0 },
      { r: 1.0, x: 0.65, y: 3.7, z: 0.45 },
      { r: 0.95, x: -0.6, y: 3.85, z: -0.4 }
    ];
    lobeSpecs.forEach((l, li) => {
      const ico = new THREE.IcosahedronGeometry(l.r, 2);
      const pos = ico.attributes.position as THREE.BufferAttribute;
      for (let i = 0; i < pos.count; i++) {
        const vx = pos.getX(i);
        const vy = pos.getY(i);
        const vz = pos.getZ(i);
        const n = 1 + Math.sin(vx * 3.1 + li) * Math.cos(vz * 2.7 - vy * 2.1) * 0.16;
        pos.setXYZ(i, vx * n, vy * n * 0.9, vz * n);
      }
      ico.translate(l.x, l.y, l.z);
      lobes.push(ico);
    });

    const crownGeo = mergeNonIndexedGeometries(lobes);
    const crownMat = new THREE.MeshStandardMaterial({
      color: '#82ba4e',
      roughness: 0.82,
      flatShading: false
    });

    const trunkMesh = new THREE.InstancedMesh(trunkGeo, trunkMat, count);
    const crownMesh = new THREE.InstancedMesh(crownGeo, crownMat, count);
    trunkMesh.castShadow = true;
    crownMesh.castShadow = true;
    crownMesh.receiveShadow = true;
    this.group.add(trunkMesh, crownMesh);

    const records: PropRecord[] = [];
    const dummy = new THREE.Object3D();
    const tint = new THREE.Color();

    items.forEach((it, idx) => {
      dummy.position.set(it.x, it.y - 0.12, it.z);
      dummy.rotation.set(0, it.rot, 0);
      dummy.scale.setScalar(it.s);
      dummy.updateMatrix();

      trunkMesh.setMatrixAt(idx, dummy.matrix);
      crownMesh.setMatrixAt(idx, dummy.matrix);

      if (idx % 3 === 0) tint.set('#d4b24c');
      else if (idx % 5 === 0) tint.set('#96c954');
      else tint.set('#6fb045');
      crownMesh.setColorAt(idx, tint);

      records.push({
        x: it.x,
        z: it.z,
        baseMatrix: dummy.matrix.clone(),
        clearedBy: new Set()
      });
    });

    this.layers.push({ meshes: [trunkMesh, crownMesh], records });
  }

  private buildRockLayer(
    items: Array<{ x: number; y: number; z: number; sx: number; sy: number; sz: number; rot: number }>
  ): void {
    const count = items.length;
    if (count === 0) return;

    const rockGeo = sculptGraniteGeometry(3, 1.4);
    const rockMat = new THREE.MeshStandardMaterial({
      color: '#7c828a',
      roughness: 0.92,
      metalness: 0.04,
      flatShading: false
    });
    const rockMesh = new THREE.InstancedMesh(rockGeo, rockMat, count);
    rockMesh.castShadow = true;
    rockMesh.receiveShadow = true;
    this.group.add(rockMesh);

    const records: PropRecord[] = [];
    const dummy = new THREE.Object3D();
    const tint = new THREE.Color();

    items.forEach((it, idx) => {
      dummy.position.set(it.x, it.y, it.z);
      dummy.rotation.set(it.rot * 0.25, it.rot, it.rot * 0.18);
      dummy.scale.set(it.sx, it.sy, it.sz);
      dummy.updateMatrix();
      rockMesh.setMatrixAt(idx, dummy.matrix);

      const g = 0.78 + ((idx * 19) % 100) / 310;
      tint.setRGB(g * 0.95, g * 0.98, g * 1.03);
      rockMesh.setColorAt(idx, tint);

      records.push({
        x: it.x,
        z: it.z,
        baseMatrix: dummy.matrix.clone(),
        clearedBy: new Set()
      });
    });

    this.layers.push({ meshes: [rockMesh], records });
  }

  private buildHeroOutcropLayer(
    items: Array<{ x: number; y: number; z: number; sx: number; sy: number; sz: number; rot: number }>
  ): void {
    const count = items.length;
    if (count === 0) return;

    const outcropGeo = sculptGraniteGeometry(3, 4.9);
    const outcropMat = new THREE.MeshStandardMaterial({
      color: '#727882',
      roughness: 0.94,
      metalness: 0.03,
      flatShading: false
    });
    const mesh = new THREE.InstancedMesh(outcropGeo, outcropMat, count);
    mesh.castShadow = true;
    mesh.receiveShadow = true;
    this.group.add(mesh);

    const records: PropRecord[] = [];
    const dummy = new THREE.Object3D();
    const tint = new THREE.Color();

    items.forEach((it, idx) => {
      dummy.position.set(it.x, it.y, it.z);
      dummy.rotation.set(it.rot * 0.15, it.rot, it.rot * 0.1);
      dummy.scale.set(it.sx, it.sy, it.sz);
      dummy.updateMatrix();
      mesh.setMatrixAt(idx, dummy.matrix);

      const g = 0.8 + ((idx * 29) % 100) / 360;
      tint.setRGB(g * 0.97, g * 0.98, g * 1.02);
      mesh.setColorAt(idx, tint);

      records.push({
        x: it.x,
        z: it.z,
        baseMatrix: dummy.matrix.clone(),
        clearedBy: new Set()
      });
    });

    this.layers.push({ meshes: [mesh], records });
  }

  private buildFloraLayer(
    items: Array<{ x: number; y: number; z: number; s: number; rot: number; color: THREE.Color }>
  ): void {
    const count = items.length;
    if (count === 0) return;

    // Crossed 3-blade grass/wildflower tuft
    const blades: THREE.BufferGeometry[] = [];
    for (let i = 0; i < 3; i++) {
      const plane = new THREE.PlaneGeometry(0.45, 0.36, 1, 2);
      plane.translate(0, 0.18, 0);
      plane.rotateY((i * Math.PI) / 3);
      blades.push(plane);
    }
    const tuftGeo = mergeNonIndexedGeometries(blades);
    const mat = new THREE.MeshStandardMaterial({
      color: '#ffffff',
      roughness: 0.85,
      side: THREE.DoubleSide
    });
    const mesh = new THREE.InstancedMesh(tuftGeo, mat, count);
    this.group.add(mesh);

    const records: PropRecord[] = [];
    const dummy = new THREE.Object3D();

    items.forEach((it, idx) => {
      dummy.position.set(it.x, it.y - 0.03, it.z);
      dummy.rotation.set(0, it.rot, 0);
      dummy.scale.setScalar(it.s);
      dummy.updateMatrix();
      mesh.setMatrixAt(idx, dummy.matrix);
      mesh.setColorAt(idx, it.color);

      records.push({
        x: it.x,
        z: it.z,
        baseMatrix: dummy.matrix.clone(),
        clearedBy: new Set()
      });
    });

    this.layers.push({ meshes: [mesh], records });
  }

  private applyRecordMatrix(layer: PropLayer, idx: number): void {
    const rec = layer.records[idx];
    const hidden = !this.day0Peek && rec.clearedBy.size > 0;
    const mat = hidden ? new THREE.Matrix4().makeScale(0, 0, 0) : rec.baseMatrix;
    for (const mesh of layer.meshes) {
      mesh.setMatrixAt(idx, mat);
    }
  }

  private markLayersDirty(): void {
    for (const layer of this.layers) {
      for (const mesh of layer.meshes) {
        mesh.instanceMatrix.needsUpdate = true;
      }
    }
  }

  clearNatureInRadius(x: number, z: number, radius: number, reasonId: string): void {
    const r2 = radius * radius;
    let changed = false;
    for (const layer of this.layers) {
      for (let i = 0; i < layer.records.length; i++) {
        const rec = layer.records[i];
        const dx = rec.x - x;
        const dz = rec.z - z;
        if (dx * dx + dz * dz <= r2) {
          rec.clearedBy.add(reasonId);
          this.applyRecordMatrix(layer, i);
          changed = true;
        }
      }
    }
    if (changed) this.markLayersDirty();
  }

  restoreNatureForReason(reasonId: string): void {
    let changed = false;
    for (const layer of this.layers) {
      for (let i = 0; i < layer.records.length; i++) {
        const rec = layer.records[i];
        if (rec.clearedBy.delete(reasonId)) {
          this.applyRecordMatrix(layer, i);
          changed = true;
        }
      }
    }
    if (changed) this.markLayersDirty();
  }

  clearAllReasons(): void {
    for (const layer of this.layers) {
      for (let i = 0; i < layer.records.length; i++) {
        layer.records[i].clearedBy.clear();
        this.applyRecordMatrix(layer, i);
      }
    }
    this.markLayersDirty();
  }

  setDay0Peek(enabled: boolean): void {
    this.day0Peek = enabled;
    for (const layer of this.layers) {
      for (let i = 0; i < layer.records.length; i++) {
        this.applyRecordMatrix(layer, i);
      }
    }
    this.markLayersDirty();
  }
}
