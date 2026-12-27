import * as THREE from 'three';
import type { Landmark } from './types';

export const WORLD_SIZE = 320;
export const HALF_WORLD = WORLD_SIZE / 2;
export const GRID_SEGMENTS = 320;
export const GRID_N = GRID_SEGMENTS + 1;
export const GRID_STEP = WORLD_SIZE / GRID_SEGMENTS; // 1.0m
export const WATER_Y = 7.5;
export const UPPER_TARN_Y = 32.6;

export const WATERFALL_POS = new THREE.Vector3(0, 20, -25);
export const LAKE_CENTER = new THREE.Vector2(2, 8);

export type SurfaceType = 0 | 1 | 2 | 3 | 4; // 0 natural, 1 animal-path, 2 dirt, 3 asphalt, 4 concrete

function clamp(v: number, min: number, max: number): number {
  return Math.max(min, Math.min(max, v));
}

function smoothstep(edge0: number, edge1: number, x: number): number {
  const t = clamp((x - edge0) / (edge1 - edge0), 0, 1);
  return t * t * (3 - 2 * t);
}

function hash2(ix: number, iz: number): number {
  const s = Math.sin(ix * 127.1 + iz * 311.7) * 43758.5453123;
  return s - Math.floor(s);
}

function valueNoise(x: number, z: number): number {
  const ix = Math.floor(x);
  const iz = Math.floor(z);
  const fx = x - ix;
  const fz = z - iz;
  const ux = fx * fx * (3 - 2 * fx);
  const uz = fz * fz * (3 - 2 * fz);
  const a = hash2(ix, iz);
  const b = hash2(ix + 1, iz);
  const c = hash2(ix, iz + 1);
  const d = hash2(ix + 1, iz + 1);
  return (a * (1 - ux) + b * ux) * (1 - uz) + (c * (1 - ux) + d * ux) * uz;
}

const ROT_COS = 0.79863551; // cos(37 deg)
const ROT_SIN = 0.60181502; // sin(37 deg)

function fbm(x: number, z: number, octaves = 4): number {
  let sum = 0;
  let amp = 0.5;
  let norm = 0;
  let px = x;
  let pz = z;
  for (let i = 0; i < octaves; i++) {
    sum += amp * valueNoise(px, pz);
    norm += amp;
    const rx = px * ROT_COS - pz * ROT_SIN;
    const rz = px * ROT_SIN + pz * ROT_COS;
    px = rx * 2.04 + 11.3;
    pz = rz * 2.04 + 7.9;
    amp *= 0.5;
  }
  return sum / norm;
}

function ridgedFbm(x: number, z: number, octaves = 5): number {
  let sum = 0;
  let amp = 0.5;
  let weight = 1.0;
  let norm = 0;
  let px = x;
  let pz = z;
  for (let i = 0; i < octaves; i++) {
    let n = 1 - Math.abs(2 * valueNoise(px, pz) - 1);
    n = n * n * weight;
    weight = clamp(n * 1.85, 0.12, 1.0);
    sum += n * amp;
    norm += amp;
    const rx = px * ROT_COS - pz * ROT_SIN;
    const rz = px * ROT_SIN + pz * ROT_COS;
    px = rx * 2.1 + 17.7;
    pz = rz * 2.1 + 23.4;
    amp *= 0.48;
  }
  return sum / norm;
}

function distToSegment(px: number, pz: number, ax: number, az: number, bx: number, bz: number): { dist: number; t: number } {
  const vx = bx - ax;
  const vz = bz - az;
  const wx = px - ax;
  const wz = pz - az;
  const lenSq = vx * vx + vz * vz;
  const t = lenSq > 0 ? clamp((wx * vx + wz * vz) / lenSq, 0, 1) : 0;
  const cx = ax + vx * t;
  const cz = az + vz * t;
  return { dist: Math.hypot(px - cx, pz - cz), t };
}

export function riverCenterX(z: number): number {
  return 4 + Math.sin((z - 30) * 0.055) * 14;
}

export function getBaseTerrainHeight(x: number, z: number): number {
  // Domain warp coordinates for natural geological bending
  const warpX = (fbm(x * 0.014 + 3.1, z * 0.014 + 8.7, 3) - 0.5) * 22;
  const warpZ = (fbm(x * 0.014 + 15.2, z * 0.014 + 2.4, 3) - 0.5) * 22;
  const wx = x + warpX;
  const wz = z + warpZ;

  // Rolling glacial valley floor (y ≈ 10..15)
  const floorBroad = (fbm(x * 0.013 + 4.1, z * 0.013 + 9.7, 4) - 0.5) * 7.5;
  const floorFine = (fbm(x * 0.065 + 17.3, z * 0.065 + 3.2, 3) - 0.5) * 1.9;
  let h = 11.4 + floorBroad + floorFine;

  const ridgeTex = ridgedFbm(wx * 0.022 + 5.4, wz * 0.022 + 9.1, 5);
  const rockDetail = ridgedFbm(x * 0.075 + 21.1, z * 0.075 + 14.3, 3);

  // 1. Northern Alpine Massif Spine (west -> Eaglecrest -> northeast)
  const segNW = distToSegment(wx, wz, -155, -112, -20, -96);
  const segNE = distToSegment(wx, wz, -20, -96, 155, -104);
  const northRidgeDist = Math.min(segNW.dist, segNE.dist);
  const northMassif = Math.exp(-(northRidgeDist * northRidgeDist) / (42 * 42));
  h += northMassif * (28 + ridgeTex * 28);

  // 2. Eaglecrest Summit (-20, -96) — sculpted pyramidal alpine horn with radiating arêtes
  const dPeak = Math.hypot((wx + 20) * 0.96, (wz + 96) * 1.05);
  const hornCone = Math.max(0, 1 - dPeak / 56);
  const anglePeak = Math.atan2(wz + 96, wx + 20);
  const aretes = Math.pow(Math.abs(Math.cos(anglePeak * 2.5 + 0.4)), 1.6) * 0.35 + 0.65;
  h += Math.pow(hornCone, 1.45) * (34 + ridgeTex * 22) * aretes;

  // 3. Ironwall Granite Buttress (-54, -18) — rugged mountain spur connected to NW massif
  // NW slope descends naturally from (-118, -74); East/SE face drops steeply into the valley!
  const spur = distToSegment(x + warpX * 0.45, z + warpZ * 0.45, -128, -82, -54, -18);
  const spurWidth = 28 - spur.t * 10;
  const spurBase = Math.exp(-(spur.dist * spur.dist) / (spurWidth * spurWidth));
  // Steep asymmetrical southeast cliff face around (-44..-32, -26..0)
  const cliffPlane = (x + 41) * 0.85 + (z + 15) * 0.52;
  const cliffShear = 1 - smoothstep(-7, 7, cliffPlane);
  const fluteRibs = (ridgedFbm(x * 0.11 + 2.2, z * 0.11 + 6.8, 3) - 0.35) * 5.5;
  const spurElevation = 28 + (1 - spur.t * 0.25) * 18 + ridgeTex * 12 + fluteRibs;
  const buttressH = 12 + spurBase * cliffShear * spurElevation;
  h = Math.max(h, buttressH);

  // Scree talus apron at Ironwall east base
  const dTalus = Math.hypot((x + 34) * 1.1, (z + 10) * 0.9);
  h += Math.exp(-(dTalus * dTalus) / (15 * 15)) * (3.5 + rockDetail * 3.5);

  // 4. Sunridge Traverse (+64, -44) & Eastern Serrated Spine
  const eastSeg1 = distToSegment(wx, wz, 34, -96, 64, -44);
  const eastSeg2 = distToSegment(wx, wz, 64, -44, 96, 22);
  const eastSeg3 = distToSegment(wx, wz, 96, 22, 138, 108);
  const eastDist = Math.min(eastSeg1.dist, eastSeg2.dist, eastSeg3.dist);
  const eastEnv = Math.exp(-(eastDist * eastDist) / (30 * 30));
  const eastNorthBias = smoothstep(135, -75, z);
  h += eastEnv * (16 + eastNorthBias * 20 + ridgeTex * 20);

  // 5. Western Glacial Moraine & Cedar Ridge
  const westSeg1 = distToSegment(wx, wz, -138, -50, -96, 18);
  const westSeg2 = distToSegment(wx, wz, -96, 18, -108, 102);
  const westDist = Math.min(westSeg1.dist, westSeg2.dist);
  const westEnv = Math.exp(-(westDist * westDist) / (34 * 34));
  h += westEnv * (16 + ridgeTex * 19);

  // Whispering Cedar Grove forested bench (-66, +48)
  const dCedar = Math.hypot(x + 66, z - 48);
  h += Math.exp(-(dCedar * dCedar) / (26 * 26)) * 5.2;

  // 6. Silverveil Waterfall Cirque & Canyon Shoulders flanking (0, -34..-18)
  for (const side of [-1, 1]) {
    const sh = distToSegment(x + warpX * 0.3, z + warpZ * 0.3, side * 24, -52, side * 20, -20);
    const shEnv = Math.exp(-(sh.dist * sh.dist) / (11 * 11));
    h += shEnv * (12 + rockDetail * 7);
  }

  // Upper Tarn & Waterfall headwaters plateau around (0, -54)
  const dPlateau = Math.hypot(x * 1.12, (z + 52) * 0.95);
  const plateauBlend = 1 - smoothstep(13, 27, dPlateau);
  h = h * (1 - plateauBlend) + (33.8 + rockDetail * 0.9) * plateauBlend;

  // Upper Tarn basin inside the plateau at (0, -54)
  const dTarn = Math.hypot(x * 0.95, (z + 54) * 1.25);
  const tarnCarve = 1 - smoothstep(8.5, 16, dTarn);
  h -= tarnCarve * 3.1;

  // Spillway channel from tarn (0, -43) to waterfall lip (0, -34)
  if (z > -46 && z < -30) {
    const spill = 1 - smoothstep(3.5, 9, Math.abs(x));
    h = h * (1 - spill * 0.85) + 32.0 * (spill * 0.85);
  }

  // Waterfall cliff drop from z = -34 to z = -17 with jagged rock ledges
  if (z >= -35 && z <= -12 && Math.abs(x) < 28) {
    const cliffWidth = 1 - smoothstep(8.5, 24, Math.abs(x));
    const tDrop = smoothstep(-34, -17, z);
    const ledge = Math.sin(tDrop * Math.PI * 3) * 0.7 + (rockDetail - 0.5) * 2.2;
    const waterfallWall = 32.4 * (1 - tDrop) + 3.0 * tDrop + ledge * Math.sin(tDrop * Math.PI);
    h = h * (1 - cliffWidth) + waterfallWall * cliffWidth;
  }

  // Trailhead Meadow (+18, +92) gentle flat grass clearing east of the river
  const dMeadow = Math.hypot((x - 18) * 0.85, z - 92);
  const meadowBlend = 1 - smoothstep(14, 29, dMeadow);
  h = h * (1 - meadowBlend) + 11.4 * meadowBlend;

  // Emerald Alpine Lake basin centered at (2, +8)
  const lakeWarp = (fbm(x * 0.04 + 2.5, z * 0.04 + 8.1, 2) - 0.5) * 0.18;
  const dLake = Math.hypot((x - LAKE_CENTER.x) / 29, (z - LAKE_CENTER.y) / 23) + lakeWarp;
  if (dLake < 1.38) {
    const lakeCarve = 1 - smoothstep(0.68, 1.22, dLake);
    const targetBed = 2.4;
    h = Math.min(h, h * (1 - lakeCarve) + targetBed * lakeCarve);
  }

  // Meandering Mountain River flowing south from lake (z = 27 .. 160)
  if (z > 24 && z <= 162) {
    const cx = riverCenterX(z);
    const distRiver = Math.abs(x - cx);
    if (distRiver < 11) {
      const riverCarve = 1 - smoothstep(2.6, 8.2, distRiver);
      const riverBed = 5.5;
      h = Math.min(h, h * (1 - riverCarve) + riverBed * riverCarve);
    }
  }

  // Subtle high-frequency micro-rock grit on mountain slopes (>18m)
  if (h > 18) {
    h += (rockDetail - 0.5) * smoothstep(18, 42, h) * 2.2;
  }

  // Keep non-lake/river terrain comfortably above WATER_Y so water mesh has zero stray puddles
  const nearLake = dLake < 1.28;
  const nearRiver = z > 24 && Math.abs(x - riverCenterX(z)) < 8.5;
  if (!nearLake && !nearRiver && h < WATER_Y + 1.35) {
    h = WATER_Y + 1.35 + (h - WATER_Y) * 0.15;
  }

  return h;
}

export class TerrainSystem {
  readonly group = new THREE.Group();
  readonly mesh: THREE.Mesh;
  readonly horizonMesh: THREE.Mesh;
  readonly waterMesh: THREE.Mesh;
  readonly tarnMesh: THREE.Mesh;
  readonly waterfallMesh: THREE.Mesh;
  readonly waterfallSprayMesh: THREE.Mesh;
  readonly plungeFoamMesh: THREE.Mesh;
  readonly mistPoints: THREE.Points;

  private readonly geometry: THREE.PlaneGeometry;
  private readonly baseHeights = new Float32Array(GRID_N * GRID_N);
  private readonly liveHeights = new Float32Array(GRID_N * GRID_N);
  private readonly surfaceGrid = new Uint8Array(GRID_N * GRID_N);
  private readonly colorAttr: THREE.BufferAttribute;

  private waterfallTex: THREE.CanvasTexture;
  private waterNormalTex: THREE.CanvasTexture;
  private mistPositions: Float32Array;
  private mistVelocities: Float32Array;
  private day0Peek = false;
  private slopeOverlay = false;

  readonly landmarks: Landmark[] = [
    {
      id: 'lake',
      name: 'Emerald Alpine Lake',
      subtitle: 'Glacial basin fed by alpine snowmelt',
      x: 2,
      y: WATER_Y + 1,
      z: 30,
      discoverRadius: 34,
      reward: 250,
      discovered: false
    },
    {
      id: 'waterfall',
      name: 'Silverveil Waterfall',
      subtitle: '25-meter cascade plunging into the northern cove',
      x: 0,
      y: 16,
      z: -21,
      discoverRadius: 28,
      reward: 250,
      discovered: false
    },
    {
      id: 'crag',
      name: 'Ironwall Granite Buttress',
      subtitle: 'Fluted 35-meter granite climbing face on the west spur',
      x: -44,
      y: 34,
      z: -12,
      discoverRadius: 28,
      reward: 250,
      discovered: false
    },
    {
      id: 'cedars',
      name: 'Whispering Cedar Grove',
      subtitle: 'Old-growth sanctuary & primary deer bedding corridor',
      x: -66,
      y: 17,
      z: 48,
      discoverRadius: 26,
      reward: 250,
      discovered: false
    },
    {
      id: 'summit',
      name: 'Eaglecrest Summit',
      subtitle: '88-meter snow-crowned alpine horn peak',
      x: -20,
      y: 84,
      z: -96,
      discoverRadius: 26,
      reward: 350,
      discovered: false
    },
    {
      id: 'sunridge',
      name: 'Sunridge Traverse',
      subtitle: 'Serrated eastern alpine spine made for ultra-runners',
      x: 64,
      y: 52,
      z: -44,
      discoverRadius: 26,
      reward: 300,
      discovered: false
    }
  ];

  constructor() {
    this.geometry = new THREE.PlaneGeometry(WORLD_SIZE, WORLD_SIZE, GRID_SEGMENTS, GRID_SEGMENTS);
    this.geometry.rotateX(-Math.PI / 2);

    const posAttr = this.geometry.attributes.position as THREE.BufferAttribute;
    const count = posAttr.count;
    const colors = new Float32Array(count * 3);

    for (let i = 0; i < count; i++) {
      const x = posAttr.getX(i);
      const z = posAttr.getZ(i);
      const h = getBaseTerrainHeight(x, z);
      this.baseHeights[i] = h;
      this.liveHeights[i] = h;
      posAttr.setY(i, h);
    }

    this.colorAttr = new THREE.BufferAttribute(colors, 3);
    this.geometry.setAttribute('color', this.colorAttr);
    this.geometry.computeVertexNormals();
    this.recomputeAllColors();

    const { normalMap, roughnessMap } = this.createTerrainDetailMaps();
    const material = new THREE.MeshStandardMaterial({
      vertexColors: true,
      normalMap,
      normalScale: new THREE.Vector2(1.15, 1.15),
      roughnessMap,
      roughness: 0.92,
      metalness: 0.03,
      flatShading: false
    });

    this.mesh = new THREE.Mesh(this.geometry, material);
    this.mesh.receiveShadow = true;
    this.mesh.castShadow = true;
    this.mesh.name = 'terrain';
    this.group.add(this.mesh);

    // Seamless 360-degree Distant Alpine Horizon Skirt
    this.horizonMesh = this.buildHorizonSkirt(material);
    this.group.add(this.horizonMesh);

    // High-Poly Animated Lake + River Water Plane
    this.waterNormalTex = this.createWaterNormalMap();
    const waterGeo = new THREE.PlaneGeometry(144, 192, 128, 160);
    waterGeo.rotateX(-Math.PI / 2);
    const wPos = waterGeo.attributes.position as THREE.BufferAttribute;
    const wCol = new Float32Array(wPos.count * 3);
    const shallowCol = new THREE.Color('#2ca6a4');
    const deepCol = new THREE.Color('#0c4a6e');
    const tmpCol = new THREE.Color();

    for (let i = 0; i < wPos.count; i++) {
      const wx = wPos.getX(i) + 2;
      const wz = wPos.getZ(i) + 64;
      const bed = this.getTerrainHeight(wx, wz);
      const depth = clamp((WATER_Y - bed) / 5.0, 0, 1);
      tmpCol.copy(shallowCol).lerp(deepCol, depth);
      wCol[i * 3] = tmpCol.r;
      wCol[i * 3 + 1] = tmpCol.g;
      wCol[i * 3 + 2] = tmpCol.b;
    }
    waterGeo.setAttribute('color', new THREE.BufferAttribute(wCol, 3));

    const waterMat = new THREE.MeshPhysicalMaterial({
      vertexColors: true,
      normalMap: this.waterNormalTex,
      normalScale: new THREE.Vector2(0.45, 0.45),
      emissive: new THREE.Color('#07222e'),
      emissiveIntensity: 0.18,
      roughness: 0.1,
      metalness: 0.06,
      clearcoat: 0.85,
      clearcoatRoughness: 0.12,
      transparent: true,
      opacity: 0.87
    });
    this.waterMesh = new THREE.Mesh(waterGeo, waterMat);
    this.waterMesh.position.set(2, WATER_Y, 64);
    this.waterMesh.receiveShadow = true;
    this.group.add(this.waterMesh);

    // Upper Tarn Water Pool
    const tarnGeo = new THREE.CircleGeometry(14.5, 48);
    tarnGeo.rotateX(-Math.PI / 2);
    const tarnMat = new THREE.MeshPhysicalMaterial({
      color: new THREE.Color('#197c92'),
      normalMap: this.waterNormalTex,
      normalScale: new THREE.Vector2(0.35, 0.35),
      roughness: 0.12,
      clearcoat: 0.8,
      transparent: true,
      opacity: 0.86
    });
    this.tarnMesh = new THREE.Mesh(tarnGeo, tarnMat);
    this.tarnMesh.position.set(0, UPPER_TARN_Y, -53);
    this.tarnMesh.receiveShadow = true;
    this.group.add(this.tarnMesh);

    // High-Poly Sculpted Silverveil Waterfall (Dual Layer)
    this.waterfallTex = this.createWaterfallTexture();
    const wfGeo = new THREE.PlaneGeometry(11.8, 34.5, 24, 48);
    const wfPos = wfGeo.attributes.position as THREE.BufferAttribute;
    for (let i = 0; i < wfPos.count; i++) {
      const lx = wfPos.getX(i);
      const ly = wfPos.getY(i);
      const t = (17.25 - ly) / 34.5;
      const curveZ = Math.sin(t * Math.PI * 0.5) * 4.8;
      const chute = Math.cos(lx * 0.65) * 0.42 + Math.sin(lx * 1.45) * 0.15;
      wfPos.setZ(i, curveZ + chute);
    }
    wfGeo.computeVertexNormals();

    const wfMat = new THREE.MeshStandardMaterial({
      map: this.waterfallTex,
      color: new THREE.Color('#e0f7ff'),
      emissive: new THREE.Color('#8be0fa'),
      emissiveIntensity: 0.32,
      roughness: 0.18,
      transparent: true,
      opacity: 0.88,
      side: THREE.DoubleSide
    });
    this.waterfallMesh = new THREE.Mesh(wfGeo, wfMat);
    this.waterfallMesh.position.set(0, 18.2, -25.4);
    this.waterfallMesh.rotation.x = -0.52;
    this.group.add(this.waterfallMesh);

    const sprayMat = new THREE.MeshStandardMaterial({
      map: this.waterfallTex,
      color: new THREE.Color('#ffffff'),
      emissive: new THREE.Color('#bae6fd'),
      emissiveIntensity: 0.25,
      transparent: true,
      opacity: 0.42,
      depthWrite: false,
      side: THREE.DoubleSide
    });
    this.waterfallSprayMesh = new THREE.Mesh(wfGeo, sprayMat);
    this.waterfallSprayMesh.position.set(0, 18.4, -24.7);
    this.waterfallSprayMesh.rotation.x = -0.52;
    this.waterfallSprayMesh.scale.set(1.08, 1.0, 1.05);
    this.group.add(this.waterfallSprayMesh);

    // Expanding Foam Ring at Plunge Pool
    const foamGeo = new THREE.RingGeometry(2.2, 8.8, 36);
    foamGeo.rotateX(-Math.PI / 2);
    const foamMat = new THREE.MeshBasicMaterial({
      color: '#ecfeff',
      transparent: true,
      opacity: 0.42,
      depthWrite: false
    });
    this.plungeFoamMesh = new THREE.Mesh(foamGeo, foamMat);
    this.plungeFoamMesh.position.set(0, WATER_Y + 0.08, -17.5);
    this.group.add(this.plungeFoamMesh);

    // Soft Circular Radial Mist Texture + Particles (260)
    const mistCount = 260;
    this.mistPositions = new Float32Array(mistCount * 3);
    this.mistVelocities = new Float32Array(mistCount * 3);
    for (let i = 0; i < mistCount; i++) {
      this.resetMistParticle(i, true);
    }
    const mistGeo = new THREE.BufferGeometry();
    mistGeo.setAttribute('position', new THREE.BufferAttribute(this.mistPositions, 3));
    const mistMat = new THREE.PointsMaterial({
      color: '#f0fcff',
      map: this.createSoftMistTexture(),
      size: 3.4,
      transparent: true,
      opacity: 0.36,
      depthWrite: false
    });
    this.mistPoints = new THREE.Points(mistGeo, mistMat);
    this.group.add(this.mistPoints);
  }

  private buildHorizonSkirt(material: THREE.Material): THREE.Mesh {
    const angSegs = 180;
    const radSegs = 28;
    const vertCount = (radSegs + 1) * (angSegs + 1);
    const positions = new Float32Array(vertCount * 3);
    const colors = new Float32Array(vertCount * 3);
    const uvs = new Float32Array(vertCount * 2);
    const indices: number[] = [];

    for (let ir = 0; ir <= radSegs; ir++) {
      const t = ir / radSegs;
      const tEase = Math.pow(t, 1.25);

      for (let ia = 0; ia <= angSegs; ia++) {
        const theta = (ia / angSegs) * Math.PI * 2;
        const cos = Math.cos(theta);
        const sin = Math.sin(theta);

        // Exact square boundary radius for the inner edge (t=0) -> circular outer edge (t=1)
        const squareR = HALF_WORLD / Math.max(Math.abs(cos), Math.abs(sin));
        const outerR = 590;
        const r = squareR * (1 - tEase) + outerR * tEase;
        const x = cos * r;
        const z = sin * r;

        let h: number;
        if (ir === 0) {
          h = getBaseTerrainHeight(clamp(x, -HALF_WORLD, HALF_WORLD), clamp(z, -HALF_WORLD, HALF_WORLD));
        } else {
          const base = getBaseTerrainHeight(x, z);
          const ridge = ridgedFbm(x * 0.011 + 8.3, z * 0.011 + 14.2, 5);
          // Keep south river outlet gently lower while raising northern/east/west alpine ranges
          const southCut = 1 - smoothstep(0.25, 0.95, sin) * 0.72;
          const climb = smoothstep(0.02, 0.85, t) * (24 + ridge * 78) * southCut;
          h = base + climb;
        }

        const vIdx = ir * (angSegs + 1) + ia;
        positions[vIdx * 3] = x;
        positions[vIdx * 3 + 1] = h;
        positions[vIdx * 3 + 2] = z;
        uvs[vIdx * 2] = x / WORLD_SIZE + 0.5;
        uvs[vIdx * 2 + 1] = z / WORLD_SIZE + 0.5;

        // Alpine rock/forest/snow vertex coloring
        const jitter = (fbm(x * 0.05, z * 0.05, 2) - 0.5) * 0.06;
        if (h > 48) {
          colors[vIdx * 3] = 0.88 + jitter * 0.4;
          colors[vIdx * 3 + 1] = 0.91 + jitter * 0.4;
          colors[vIdx * 3 + 2] = 0.96;
        } else if (h > 28) {
          const rock = 0.41 + jitter;
          colors[vIdx * 3] = rock;
          colors[vIdx * 3 + 1] = rock + 0.01;
          colors[vIdx * 3 + 2] = rock + 0.04;
        } else {
          colors[vIdx * 3] = 0.21 + jitter;
          colors[vIdx * 3 + 1] = 0.36 + jitter;
          colors[vIdx * 3 + 2] = 0.2 + jitter;
        }
      }
    }

    for (let ir = 0; ir < radSegs; ir++) {
      for (let ia = 0; ia < angSegs; ia++) {
        const a = ir * (angSegs + 1) + ia;
        const b = a + 1;
        const c = (ir + 1) * (angSegs + 1) + ia;
        const d = c + 1;
        indices.push(a, c, b);
        indices.push(b, c, d);
      }
    }

    const geo = new THREE.BufferGeometry();
    geo.setAttribute('position', new THREE.BufferAttribute(positions, 3));
    geo.setAttribute('color', new THREE.BufferAttribute(colors, 3));
    geo.setAttribute('uv', new THREE.BufferAttribute(uvs, 2));
    geo.setIndex(indices);
    geo.computeVertexNormals();

    const skirt = new THREE.Mesh(geo, material);
    skirt.receiveShadow = true;
    return skirt;
  }

  private createTerrainDetailMaps(): {
    normalMap: THREE.CanvasTexture;
    roughnessMap: THREE.CanvasTexture;
  } {
    const size = 256;
    const nCanvas = document.createElement('canvas');
    nCanvas.width = size;
    nCanvas.height = size;
    const nCtx = nCanvas.getContext('2d')!;
    const nImg = nCtx.createImageData(size, size);

    const rCanvas = document.createElement('canvas');
    rCanvas.width = size;
    rCanvas.height = size;
    const rCtx = rCanvas.getContext('2d')!;
    const rImg = rCtx.createImageData(size, size);

    const heightAt = (ix: number, iy: number): number => {
      const px = ((ix % size) + size) % size;
      const py = ((iy % size) + size) % size;
      const ax = (px / size) * Math.PI * 2;
      const ay = (py / size) * Math.PI * 2;
      const h1 = Math.sin(ax * 3 + Math.cos(ay * 2)) * 0.35;
      const h2 = Math.cos(ay * 5 - Math.sin(ax * 4)) * 0.25;
      const h3 = (hash2(px, py) - 0.5) * 0.4;
      return h1 + h2 + h3;
    };

    const grid = new Float32Array(size * size);
    for (let y = 0; y < size; y++) {
      for (let x = 0; x < size; x++) {
        grid[y * size + x] = heightAt(x, y);
      }
    }

    for (let y = 0; y < size; y++) {
      for (let x = 0; x < size; x++) {
        const xm = (x - 1 + size) % size;
        const xp = (x + 1) % size;
        const ym = (y - 1 + size) % size;
        const yp = (y + 1) % size;

        const dx = (grid[y * size + xp] - grid[y * size + xm]) * 1.4;
        const dy = (grid[yp * size + x] - grid[ym * size + x]) * 1.4;
        const len = Math.hypot(-dx, -dy, 1.0);
        const nx = (-dx / len) * 0.5 + 0.5;
        const ny = (-dy / len) * 0.5 + 0.5;
        const nz = (1.0 / len) * 0.5 + 0.5;

        const p = (y * size + x) * 4;
        nImg.data[p] = Math.round(nx * 255);
        nImg.data[p + 1] = Math.round(ny * 255);
        nImg.data[p + 2] = Math.round(nz * 255);
        nImg.data[p + 3] = 255;

        const rough = Math.round((0.76 + (grid[y * size + x] + 0.5) * 0.18) * 255);
        rImg.data[p] = rough;
        rImg.data[p + 1] = rough;
        rImg.data[p + 2] = rough;
        rImg.data[p + 3] = 255;
      }
    }

    nCtx.putImageData(nImg, 0, 0);
    rCtx.putImageData(rImg, 0, 0);

    const normalMap = new THREE.CanvasTexture(nCanvas);
    normalMap.wrapS = THREE.RepeatWrapping;
    normalMap.wrapT = THREE.RepeatWrapping;
    normalMap.repeat.set(44, 44);

    const roughnessMap = new THREE.CanvasTexture(rCanvas);
    roughnessMap.wrapS = THREE.RepeatWrapping;
    roughnessMap.wrapT = THREE.RepeatWrapping;
    roughnessMap.repeat.set(44, 44);

    return { normalMap, roughnessMap };
  }

  private createWaterNormalMap(): THREE.CanvasTexture {
    const size = 256;
    const canvas = document.createElement('canvas');
    canvas.width = size;
    canvas.height = size;
    const ctx = canvas.getContext('2d')!;
    const img = ctx.createImageData(size, size);

    const waveH = (x: number, y: number): number => {
      const u = (x / size) * Math.PI * 2;
      const v = (y / size) * Math.PI * 2;
      return (
        Math.sin(u * 3 + Math.sin(v * 2)) * 0.4 +
        Math.cos(v * 5 + Math.cos(u * 4)) * 0.35 +
        Math.sin((u + v) * 7) * 0.25
      );
    };

    for (let y = 0; y < size; y++) {
      for (let x = 0; x < size; x++) {
        const dx = (waveH(x + 1, y) - waveH(x - 1, y)) * 1.1;
        const dy = (waveH(x, y + 1) - waveH(x, y - 1)) * 1.1;
        const len = Math.hypot(-dx, -dy, 1);
        const p = (y * size + x) * 4;
        img.data[p] = Math.round(((-dx / len) * 0.5 + 0.5) * 255);
        img.data[p + 1] = Math.round(((-dy / len) * 0.5 + 0.5) * 255);
        img.data[p + 2] = Math.round(((1 / len) * 0.5 + 0.5) * 255);
        img.data[p + 3] = 255;
      }
    }
    ctx.putImageData(img, 0, 0);

    const tex = new THREE.CanvasTexture(canvas);
    tex.wrapS = THREE.RepeatWrapping;
    tex.wrapT = THREE.RepeatWrapping;
    tex.repeat.set(16, 20);
    return tex;
  }

  private createSoftMistTexture(): THREE.CanvasTexture {
    const canvas = document.createElement('canvas');
    canvas.width = 64;
    canvas.height = 64;
    const ctx = canvas.getContext('2d')!;
    const g = ctx.createRadialGradient(32, 32, 2, 32, 32, 30);
    g.addColorStop(0, 'rgba(255, 255, 255, 0.95)');
    g.addColorStop(0.45, 'rgba(235, 250, 255, 0.45)');
    g.addColorStop(1, 'rgba(235, 250, 255, 0)');
    ctx.fillStyle = g;
    ctx.fillRect(0, 0, 64, 64);
    const tex = new THREE.CanvasTexture(canvas);
    tex.needsUpdate = true;
    return tex;
  }

  private createWaterfallTexture(): THREE.CanvasTexture {
    const canvas = document.createElement('canvas');
    canvas.width = 128;
    canvas.height = 256;
    const ctx = canvas.getContext('2d')!;
    const grad = ctx.createLinearGradient(0, 0, 128, 0);
    grad.addColorStop(0, 'rgba(130, 215, 240, 0.22)');
    grad.addColorStop(0.22, 'rgba(220, 250, 255, 0.9)');
    grad.addColorStop(0.5, 'rgba(255, 255, 255, 0.98)');
    grad.addColorStop(0.78, 'rgba(220, 250, 255, 0.9)');
    grad.addColorStop(1, 'rgba(130, 215, 240, 0.22)');
    ctx.fillStyle = grad;
    ctx.fillRect(0, 0, 128, 256);

    for (let i = 0; i < 220; i++) {
      const x = Math.random() * 128;
      const y = Math.random() * 256;
      const h = 10 + Math.random() * 38;
      ctx.fillStyle = `rgba(255, 255, 255, ${0.22 + Math.random() * 0.55})`;
      ctx.fillRect(x, y, 1.5 + Math.random() * 2.5, h);
    }

    const tex = new THREE.CanvasTexture(canvas);
    tex.wrapS = THREE.RepeatWrapping;
    tex.wrapT = THREE.RepeatWrapping;
    tex.repeat.set(1, 2);
    return tex;
  }

  private resetMistParticle(i: number, randomLife = false): void {
    const angle = Math.random() * Math.PI * 2;
    const rad = Math.random() * 8.2;
    this.mistPositions[i * 3] = Math.cos(angle) * rad;
    this.mistPositions[i * 3 + 1] = WATER_Y + 0.35 + (randomLife ? Math.random() * 6.5 : 0);
    this.mistPositions[i * 3 + 2] = -18 + Math.sin(angle) * rad * 0.72;

    this.mistVelocities[i * 3] = (Math.random() - 0.5) * 1.6;
    this.mistVelocities[i * 3 + 1] = 1.7 + Math.random() * 2.4;
    this.mistVelocities[i * 3 + 2] = (Math.random() - 0.5) * 1.6 + 0.65;
  }

  update(dt: number, elapsed: number): void {
    this.waterfallTex.offset.y -= dt * 1.45;
    this.waterNormalTex.offset.x += dt * 0.03;
    this.waterNormalTex.offset.y -= dt * 0.045;

    this.waterMesh.position.y = WATER_Y + Math.sin(elapsed * 1.4) * 0.035;
    this.plungeFoamMesh.scale.setScalar(0.92 + Math.sin(elapsed * 2.6) * 0.08);
    (this.plungeFoamMesh.material as THREE.MeshBasicMaterial).opacity = 0.34 + Math.sin(elapsed * 2.6) * 0.08;

    const count = this.mistPositions.length / 3;
    for (let i = 0; i < count; i++) {
      this.mistPositions[i * 3] += this.mistVelocities[i * 3] * dt;
      this.mistPositions[i * 3 + 1] += this.mistVelocities[i * 3 + 1] * dt;
      this.mistPositions[i * 3 + 2] += this.mistVelocities[i * 3 + 2] * dt;
      if (this.mistPositions[i * 3 + 1] > WATER_Y + 9.0) {
        this.resetMistParticle(i, false);
      }
    }
    (this.mistPoints.geometry.attributes.position as THREE.BufferAttribute).needsUpdate = true;
  }

  private gridIndex(ix: number, iz: number): number {
    const cx = clamp(ix, 0, GRID_SEGMENTS);
    const cz = clamp(iz, 0, GRID_SEGMENTS);
    return cz * GRID_N + cx;
  }

  getTerrainHeight(x: number, z: number): number {
    const fx = clamp((x + HALF_WORLD) / GRID_STEP, 0, GRID_SEGMENTS);
    const fz = clamp((z + HALF_WORLD) / GRID_STEP, 0, GRID_SEGMENTS);
    const ix = Math.min(Math.floor(fx), GRID_SEGMENTS - 1);
    const iz = Math.min(Math.floor(fz), GRID_SEGMENTS - 1);
    const tx = fx - ix;
    const tz = fz - iz;

    const heights = this.day0Peek ? this.baseHeights : this.liveHeights;
    const h00 = heights[iz * GRID_N + ix];
    const h10 = heights[iz * GRID_N + ix + 1];
    const h01 = heights[(iz + 1) * GRID_N + ix];
    const h11 = heights[(iz + 1) * GRID_N + ix + 1];

    return (h00 * (1 - tx) + h10 * tx) * (1 - tz) + (h01 * (1 - tx) + h11 * tx) * tz;
  }

  getTerrainNormal(x: number, z: number): THREE.Vector3 {
    const eps = 1.0;
    const hL = this.getTerrainHeight(x - eps, z);
    const hR = this.getTerrainHeight(x + eps, z);
    const hD = this.getTerrainHeight(x, z - eps);
    const hU = this.getTerrainHeight(x, z + eps);
    return new THREE.Vector3(hL - hR, 2 * eps, hD - hU).normalize();
  }

  getTerrainSlopeDeg(x: number, z: number): number {
    const n = this.getTerrainNormal(x, z);
    const angle = Math.acos(clamp(n.y, 0, 1));
    return (angle * 180) / Math.PI;
  }

  isWaterAt(x: number, z: number): boolean {
    const h = this.getTerrainHeight(x, z);
    if (h < WATER_Y + 0.15 && z > -24) return true;
    const dTarn = Math.hypot(x, z + 53);
    if (dTarn < 14 && h < UPPER_TARN_Y + 0.15) return true;
    return false;
  }

  private computeVertexColor(idx: number, useBase: boolean): [number, number, number] {
    const ix = idx % GRID_N;
    const iz = Math.floor(idx / GRID_N);
    const x = -HALF_WORLD + ix * GRID_STEP;
    const z = -HALF_WORLD + iz * GRID_STEP;
    const heights = useBase ? this.baseHeights : this.liveHeights;
    const h = heights[idx];

    const hL = heights[this.gridIndex(ix - 1, iz)];
    const hR = heights[this.gridIndex(ix + 1, iz)];
    const hD = heights[this.gridIndex(ix, iz - 1)];
    const hU = heights[this.gridIndex(ix, iz + 1)];
    const slope = Math.hypot(hR - hL, hU - hD) / (2 * GRID_STEP);
    const slopeDeg = (Math.atan(slope) * 180) / Math.PI;

    if (this.slopeOverlay) {
      if (slopeDeg < 14) return [0.24, 0.72, 0.4];
      if (slopeDeg < 24) return [0.24, 0.56, 0.88];
      if (slopeDeg < 35) return [0.92, 0.45, 0.22];
      return [0.75, 0.18, 0.25];
    }

    const surf: SurfaceType = useBase
      ? (this.surfaceGrid[idx] === 1 ? 1 : 0)
      : (this.surfaceGrid[idx] as SurfaceType);

    if (surf === 3) return [0.16, 0.17, 0.2];
    if (surf === 4) return [0.46, 0.47, 0.5];
    if (surf === 2) return [0.54, 0.41, 0.27];
    if (surf === 1) return [0.42, 0.41, 0.27];

    // Concavity / crevice AO: gullies darken slightly & hold snow longer
    const avgNeighbor = (hL + hR + hD + hU) * 0.25;
    const concavity = clamp((avgNeighbor - h) * 0.35, -0.14, 0.18);
    const ao = 1 - Math.max(0, concavity) * 0.65;
    const jitter = (fbm(x * 0.08, z * 0.08, 2) - 0.5) * 0.055;

    if (h < WATER_Y + 0.6) {
      // River pebbles & wet shoreline granite
      return [(0.55 + jitter) * ao, (0.5 + jitter) * ao, (0.4 + jitter) * ao];
    }

    // Alpine snowline modulated by slope (steep walls stay bare granite) and gully shade
    const snowThreshold = 45.5 + slope * 13 - concavity * 12 + jitter * 8;
    if (h > snowThreshold && slope < 1.15) {
      return [0.89 + jitter * 0.2, 0.92 + jitter * 0.2, 0.97];
    }

    // Exposed granite cliffs & high alpine scree with horizontal geological strata
    if (slope > 0.56 || h > 37) {
      const strata = Math.sin(h * 0.95 + x * 0.06) * 0.045;
      const baseRock = (0.43 + strata + jitter) * ao;
      return [baseRock, baseRock + 0.012, baseRock + 0.036];
    }

    // Subalpine heather & tundra grass
    if (h > 23) {
      const blend = smoothstep(23, 37, h);
      const r = (0.31 + blend * 0.08 + jitter) * ao;
      const g = (0.46 - blend * 0.05 + jitter) * ao;
      const b = (0.21 + blend * 0.07 + jitter) * ao;
      return [r, g, b];
    }

    // Lush valley floor with subtle cedar forest shade & meadow warmth
    const cedarShade = Math.hypot(x + 66, z - 48) < 28 ? -0.045 : 0;
    const meadowWarm = Math.hypot(x - 18, z - 92) < 26 ? 0.035 : 0;
    return [
      clamp((0.23 + jitter + cedarShade + meadowWarm) * ao, 0.08, 0.9),
      clamp((0.46 + jitter + meadowWarm * 0.6) * ao, 0.14, 0.9),
      clamp((0.2 + jitter) * ao, 0.06, 0.9)
    ];
  }

  private recomputeLocalNormals(minX: number, maxX: number, minZ: number, maxZ: number): void {
    const normAttr = this.geometry.attributes.normal as THREE.BufferAttribute;
    const x0 = Math.max(0, minX - 1);
    const x1 = Math.min(GRID_SEGMENTS, maxX + 1);
    const z0 = Math.max(0, minZ - 1);
    const z1 = Math.min(GRID_SEGMENTS, maxZ + 1);

    for (let iz = z0; iz <= z1; iz++) {
      for (let ix = x0; ix <= x1; ix++) {
        const hL = this.liveHeights[this.gridIndex(ix - 1, iz)];
        const hR = this.liveHeights[this.gridIndex(ix + 1, iz)];
        const hD = this.liveHeights[this.gridIndex(ix, iz - 1)];
        const hU = this.liveHeights[this.gridIndex(ix, iz + 1)];
        const nx = hL - hR;
        const ny = 2 * GRID_STEP;
        const nz = hD - hU;
        const len = Math.hypot(nx, ny, nz) || 1;
        const idx = iz * GRID_N + ix;
        normAttr.setXYZ(idx, nx / len, ny / len, nz / len);
      }
    }
    normAttr.needsUpdate = true;
  }

  recomputeAllColors(): void {
    const count = this.baseHeights.length;
    for (let i = 0; i < count; i++) {
      const [r, g, b] = this.computeVertexColor(i, this.day0Peek);
      this.colorAttr.setXYZ(i, r, g, b);
    }
    this.colorAttr.needsUpdate = true;
  }

  paintSurface(
    wx: number,
    wz: number,
    radius: number,
    surface: SurfaceType,
    flattenTargetY?: number
  ): void {
    const minX = Math.max(0, Math.floor((wx - radius + HALF_WORLD) / GRID_STEP));
    const maxX = Math.min(GRID_SEGMENTS, Math.ceil((wx + radius + HALF_WORLD) / GRID_STEP));
    const minZ = Math.max(0, Math.floor((wz - radius + HALF_WORLD) / GRID_STEP));
    const maxZ = Math.min(GRID_SEGMENTS, Math.ceil((wz + radius + HALF_WORLD) / GRID_STEP));

    const posAttr = this.geometry.attributes.position as THREE.BufferAttribute;
    let changedHeight = false;

    for (let iz = minZ; iz <= maxZ; iz++) {
      for (let ix = minX; ix <= maxX; ix++) {
        const vx = -HALF_WORLD + ix * GRID_STEP;
        const vz = -HALF_WORLD + iz * GRID_STEP;
        const dist = Math.hypot(vx - wx, vz - wz);
        if (dist > radius) continue;

        const idx = iz * GRID_N + ix;
        if (surface === 1 && this.surfaceGrid[idx] >= 2) continue;
        this.surfaceGrid[idx] = surface;

        if (flattenTargetY !== undefined) {
          const blend = 1 - smoothstep(radius * 0.45, radius, dist);
          const nextH = this.liveHeights[idx] * (1 - blend) + flattenTargetY * blend;
          this.liveHeights[idx] = nextH;
          if (!this.day0Peek) {
            posAttr.setY(idx, nextH);
          }
          changedHeight = true;
        }

        if (!this.day0Peek) {
          const [r, g, b] = this.computeVertexColor(idx, false);
          this.colorAttr.setXYZ(idx, r, g, b);
        }
      }
    }

    if (changedHeight && !this.day0Peek) {
      posAttr.needsUpdate = true;
      this.recomputeLocalNormals(minX, maxX, minZ, maxZ);
    }
    this.colorAttr.needsUpdate = true;
  }

  clearPlayerSurfaces(): void {
    const posAttr = this.geometry.attributes.position as THREE.BufferAttribute;
    for (let i = 0; i < this.surfaceGrid.length; i++) {
      if (this.surfaceGrid[i] >= 2) {
        this.surfaceGrid[i] = 0;
      }
      this.liveHeights[i] = this.baseHeights[i];
      posAttr.setY(i, this.baseHeights[i]);
    }
    posAttr.needsUpdate = true;
    this.geometry.computeVertexNormals();
    this.recomputeAllColors();
  }

  setDay0Peek(enabled: boolean): void {
    this.day0Peek = enabled;
    const posAttr = this.geometry.attributes.position as THREE.BufferAttribute;
    const src = enabled ? this.baseHeights : this.liveHeights;
    for (let i = 0; i < src.length; i++) {
      posAttr.setY(i, src[i]);
    }
    posAttr.needsUpdate = true;
    this.geometry.computeVertexNormals();
    this.recomputeAllColors();
  }

  setSlopeOverlay(enabled: boolean): void {
    this.slopeOverlay = enabled;
    this.recomputeAllColors();
  }
}
