import * as THREE from 'three';
import { TerrainSystem, WATER_Y } from './terrain';
import type { AnimalSpecies, PlacedBuilding, TrailEdge, TrailNode, WildlifeCorridor } from './types';

interface AnimalAgent {
  corridorIndex: number;
  species: AnimalSpecies;
  mesh: THREE.Group;
  legs: THREE.Object3D[];
  wings?: [THREE.Object3D, THREE.Object3D];
  progress: number;
  speed: number;
  lateralOffset: number;
  phase: number;
  divertingToCasino: boolean;
}

export class WildlifeSystem {
  readonly group = new THREE.Group();
  readonly overlayGroup = new THREE.Group();

  readonly corridors: WildlifeCorridor[] = [
    {
      id: 'deer-corridor',
      name: 'Cedar-Lake Deer Trail',
      species: 'deer',
      points: [
        [-68, 46],
        [-48, 36],
        [-30, 18],
        [-28, 2],
        [-42, -4],
        [-62, 16],
        [-74, 34]
      ],
      integrity: 100,
      protectedCount: 0
    },
    {
      id: 'bear-corridor',
      name: 'Silverveil Bear & Salmon Run',
      species: 'bear',
      points: [
        [24, -10],
        [34, 4],
        [36, 22],
        [30, 48],
        [26, 72],
        [38, 66],
        [46, 34],
        [40, 2]
      ],
      integrity: 100,
      protectedCount: 0
    },
    {
      id: 'goat-corridor',
      name: 'Ironwall Ibex Ledge',
      species: 'goat',
      points: [
        [-64, -26],
        [-48, -22],
        [-42, -8],
        [-58, -4],
        [-72, -14]
      ],
      integrity: 100,
      protectedCount: 0
    },
    {
      id: 'eagle-corridor',
      name: 'Eaglecrest Thermal Spiral',
      species: 'eagle',
      points: [
        [-48, -20],
        [-26, -68],
        [12, -74],
        [48, -42],
        [10, -24],
        [-32, -14]
      ],
      isAerial: true,
      integrity: 100,
      protectedCount: 0
    }
  ];

  private readonly curves: THREE.CatmullRomCurve3[] = [];
  private readonly overlayMeshes: THREE.Mesh[] = [];
  private readonly agents: AnimalAgent[] = [];
  private overlayVisible = false;
  private dumpsterBearNotified = false;

  constructor(private readonly terrain: TerrainSystem) {
    this.overlayGroup.visible = false;
    this.group.add(this.overlayGroup);

    this.corridors.forEach((corridor, cIdx) => {
      const vecPoints = corridor.points.map(([x, z]) => {
        const y = corridor.isAerial
          ? Math.max(terrain.getTerrainHeight(x, z) + 18, 56)
          : Math.max(terrain.getTerrainHeight(x, z) + 0.15, WATER_Y + 0.4);
        return new THREE.Vector3(x, y, z);
      });

      const curve = new THREE.CatmullRomCurve3(vecPoints, true, 'catmullrom', 0.45);
      this.curves.push(curve);

      // Etch natural animal game trails on ground corridors
      if (!corridor.isAerial) {
        const samples = 54;
        for (let i = 0; i < samples; i++) {
          const p = curve.getPointAt(i / samples);
          terrain.paintSurface(p.x, p.z, 1.8, 1);
        }
      }

      // Build glowing overlay tube
      const tubePts: THREE.Vector3[] = [];
      for (let i = 0; i <= 72; i++) {
        const p = curve.getPointAt((i % 72) / 72);
        const groundY = corridor.isAerial ? p.y : terrain.getTerrainHeight(p.x, p.z) + 0.85;
        tubePts.push(new THREE.Vector3(p.x, groundY, p.z));
      }
      const overlayCurve = new THREE.CatmullRomCurve3(tubePts, true);
      const tubeGeo = new THREE.TubeGeometry(overlayCurve, 96, corridor.isAerial ? 0.45 : 0.6, 6, true);
      const tubeMat = new THREE.MeshBasicMaterial({
        color: '#22c55e',
        transparent: true,
        opacity: 0.72
      });
      const tubeMesh = new THREE.Mesh(tubeGeo, tubeMat);
      this.overlayMeshes.push(tubeMesh);
      this.overlayGroup.add(tubeMesh);

      this.spawnCorridorAgents(cIdx, corridor);
    });
  }

  getCorridorPolylines(): Array<Array<[number, number]>> {
    return this.curves
      .filter((_, i) => !this.corridors[i].isAerial)
      .map((curve) => {
        const pts: Array<[number, number]> = [];
        for (let i = 0; i < 40; i++) {
          const p = curve.getPointAt(i / 40);
          pts.push([p.x, p.z]);
        }
        return pts;
      });
  }

  private spawnCorridorAgents(corridorIndex: number, corridor: WildlifeCorridor): void {
    const counts: Record<AnimalSpecies, number> = {
      deer: 6,
      bear: 3,
      goat: 4,
      eagle: 3
    };
    const count = counts[corridor.species];

    for (let i = 0; i < count; i++) {
      const built = this.createAnimalMesh(corridor.species, i === 0 && corridor.species === 'deer');
      const agent: AnimalAgent = {
        corridorIndex,
        species: corridor.species,
        mesh: built.group,
        legs: built.legs,
        wings: built.wings,
        progress: (i / count + Math.random() * 0.08) % 1,
        speed:
          corridor.species === 'eagle'
            ? 0.032 + Math.random() * 0.008
            : corridor.species === 'deer'
              ? 0.018 + Math.random() * 0.005
              : corridor.species === 'bear'
                ? 0.011 + Math.random() * 0.003
                : 0.013 + Math.random() * 0.004,
        lateralOffset: (i % 2 === 0 ? 1 : -1) * (0.6 + Math.random() * 1.3),
        phase: Math.random() * Math.PI * 2,
        divertingToCasino: false
      };
      this.agents.push(agent);
      this.group.add(built.group);
    }
  }

  private createAnimalMesh(
    species: AnimalSpecies,
    hasAntlers: boolean
  ): { group: THREE.Group; legs: THREE.Object3D[]; wings?: [THREE.Object3D, THREE.Object3D] } {
    const g = new THREE.Group();
    const legs: THREE.Object3D[] = [];

    if (species === 'deer') {
      const coat = new THREE.MeshStandardMaterial({ color: '#b07648', roughness: 0.82 });
      const belly = new THREE.MeshStandardMaterial({ color: '#e6d5bc', roughness: 0.9 });

      const body = new THREE.Mesh(new THREE.CapsuleGeometry(0.28, 0.72, 6, 12), coat);
      body.rotation.x = Math.PI / 2;
      body.position.y = 0.88;
      body.castShadow = true;
      g.add(body);

      const neck = new THREE.Mesh(new THREE.CylinderGeometry(0.11, 0.16, 0.56, 10), coat);
      neck.position.set(0, 1.24, 0.54);
      neck.rotation.x = 0.38;
      g.add(neck);

      const head = new THREE.Mesh(new THREE.CapsuleGeometry(0.13, 0.22, 5, 10), coat);
      head.rotation.x = Math.PI / 2 + 0.18;
      head.position.set(0, 1.48, 0.72);
      g.add(head);

      for (const side of [-1, 1]) {
        const ear = new THREE.Mesh(new THREE.ConeGeometry(0.055, 0.16, 6), coat);
        ear.position.set(side * 0.12, 1.6, 0.62);
        ear.rotation.z = side * -0.55;
        ear.rotation.x = -0.25;
        g.add(ear);
      }

      const tail = new THREE.Mesh(new THREE.SphereGeometry(0.1, 8, 6), belly);
      tail.position.set(0, 0.94, -0.64);
      g.add(tail);

      if (hasAntlers) {
        const antlerMat = new THREE.MeshStandardMaterial({ color: '#eadcc6', roughness: 0.65 });
        for (const side of [-1, 1]) {
          const beam = new THREE.Mesh(new THREE.CylinderGeometry(0.02, 0.032, 0.46, 8), antlerMat);
          beam.position.set(side * 0.14, 1.78, 0.65);
          beam.rotation.z = side * -0.42;
          beam.rotation.x = -0.22;
          const tine = new THREE.Mesh(new THREE.CylinderGeometry(0.012, 0.02, 0.22, 6), antlerMat);
          tine.position.set(side * 0.22, 1.88, 0.74);
          tine.rotation.x = 0.4;
          g.add(beam, tine);
        }
      }

      const legGeo = new THREE.CylinderGeometry(0.055, 0.042, 0.68, 8);
      legGeo.translate(0, -0.34, 0);
      for (const [lx, lz] of [
        [-0.17, 0.42],
        [0.17, 0.42],
        [-0.17, -0.42],
        [0.17, -0.42]
      ]) {
        const leg = new THREE.Mesh(legGeo, coat);
        leg.position.set(lx, 0.7, lz);
        leg.castShadow = true;
        g.add(leg);
        legs.push(leg);
      }
      return { group: g, legs };
    }

    if (species === 'bear') {
      const fur = new THREE.MeshStandardMaterial({ color: '#4d3221', roughness: 0.92 });
      const snoutMat = new THREE.MeshStandardMaterial({ color: '#8c6648', roughness: 0.85 });

      const body = new THREE.Mesh(new THREE.CapsuleGeometry(0.46, 0.84, 8, 14), fur);
      body.rotation.x = Math.PI / 2;
      body.position.y = 0.94;
      body.castShadow = true;
      g.add(body);

      const hump = new THREE.Mesh(new THREE.SphereGeometry(0.42, 12, 10), fur);
      hump.position.set(0, 1.2, 0.34);
      hump.scale.set(0.95, 0.82, 1.0);
      g.add(hump);

      const head = new THREE.Mesh(new THREE.SphereGeometry(0.3, 12, 10), fur);
      head.position.set(0, 1.12, 0.96);
      g.add(head);

      const snout = new THREE.Mesh(new THREE.CapsuleGeometry(0.12, 0.16, 6, 10), snoutMat);
      snout.rotation.x = Math.PI / 2;
      snout.position.set(0, 1.04, 1.24);
      g.add(snout);

      for (const side of [-1, 1]) {
        const ear = new THREE.Mesh(new THREE.SphereGeometry(0.08, 8, 8), fur);
        ear.position.set(side * 0.2, 1.36, 0.9);
        g.add(ear);
      }

      const legGeo = new THREE.CylinderGeometry(0.13, 0.11, 0.62, 10);
      legGeo.translate(0, -0.3, 0);
      for (const [lx, lz] of [
        [-0.28, 0.48],
        [0.28, 0.48],
        [-0.28, -0.48],
        [0.28, -0.48]
      ]) {
        const leg = new THREE.Mesh(legGeo, fur);
        leg.position.set(lx, 0.62, lz);
        leg.castShadow = true;
        g.add(leg);
        legs.push(leg);
      }
      return { group: g, legs };
    }

    if (species === 'goat') {
      const wool = new THREE.MeshStandardMaterial({ color: '#f3f1ea', roughness: 0.9 });
      const hornMat = new THREE.MeshStandardMaterial({ color: '#3b3732', roughness: 0.68 });

      const body = new THREE.Mesh(new THREE.CapsuleGeometry(0.25, 0.56, 6, 12), wool);
      body.rotation.x = Math.PI / 2;
      body.position.y = 0.74;
      body.castShadow = true;
      g.add(body);

      const head = new THREE.Mesh(new THREE.CapsuleGeometry(0.13, 0.18, 6, 10), wool);
      head.rotation.x = Math.PI / 2 + 0.25;
      head.position.set(0, 1.06, 0.56);
      g.add(head);

      for (const side of [-1, 1]) {
        const horn = new THREE.Mesh(new THREE.CylinderGeometry(0.02, 0.045, 0.38, 8), hornMat);
        horn.position.set(side * 0.09, 1.28, 0.46);
        horn.rotation.x = -0.58;
        horn.rotation.z = side * -0.15;
        g.add(horn);
      }

      const legGeo = new THREE.CylinderGeometry(0.055, 0.045, 0.52, 8);
      legGeo.translate(0, -0.26, 0);
      for (const [lx, lz] of [
        [-0.16, 0.34],
        [0.16, 0.34],
        [-0.16, -0.34],
        [0.16, -0.34]
      ]) {
        const leg = new THREE.Mesh(legGeo, wool);
        leg.position.set(lx, 0.54, lz);
        g.add(leg);
        legs.push(leg);
      }
      return { group: g, legs };
    }

    // Golden Eagle
    const feather = new THREE.MeshStandardMaterial({ color: '#5c4128', roughness: 0.8 });
    const headMat = new THREE.MeshStandardMaterial({ color: '#e6d39a', roughness: 0.8 });
    const body = new THREE.Mesh(new THREE.CapsuleGeometry(0.15, 0.68, 6, 10), feather);
    body.rotation.x = Math.PI / 2;
    g.add(body);

    const tailFan = new THREE.Mesh(new THREE.ConeGeometry(0.28, 0.45, 6), feather);
    tailFan.rotation.x = -Math.PI / 2;
    tailFan.scale.set(1.3, 1, 0.25);
    tailFan.position.set(0, 0, -0.55);
    g.add(tailFan);

    const head = new THREE.Mesh(new THREE.SphereGeometry(0.14, 10, 8), headMat);
    head.position.set(0, 0.04, 0.46);
    g.add(head);

    const leftWingPivot = new THREE.Group();
    const rightWingPivot = new THREE.Group();
    const innerWingGeo = new THREE.BoxGeometry(0.95, 0.05, 0.44);
    const tipWingGeo = new THREE.BoxGeometry(0.7, 0.04, 0.3);

    const lInner = new THREE.Mesh(innerWingGeo, feather);
    lInner.position.set(-0.48, 0, 0.02);
    const lTip = new THREE.Mesh(tipWingGeo, feather);
    lTip.position.set(-1.18, 0.04, -0.1);
    lTip.rotation.y = 0.25;
    leftWingPivot.add(lInner, lTip);

    const rInner = new THREE.Mesh(innerWingGeo, feather);
    rInner.position.set(0.48, 0, 0.02);
    const rTip = new THREE.Mesh(tipWingGeo, feather);
    rTip.position.set(1.18, 0.04, -0.1);
    rTip.rotation.y = -0.25;
    rightWingPivot.add(rInner, rTip);

    g.add(leftWingPivot, rightWingPivot);
    return { group: g, legs, wings: [leftWingPivot, rightWingPivot] };
  }

  evaluateEcology(
    nodes: TrailNode[],
    edges: TrailEdge[],
    buildings: PlacedBuilding[]
  ): { averageIntegrity: number; dumpsterBearEvent: boolean } {
    const bridges = buildings.filter((b) => b.type === 'bridge');
    const vegasBuildings = buildings.filter((b) =>
      ['casino', 'billboard', 'parking', 'gondola', 'skywalk'].includes(b.type)
    );
    const casinos = buildings.filter((b) => b.type === 'casino');

    let sumIntegrity = 0;
    let dumpsterBearEvent = false;

    const nodeMap = new Map(nodes.map((n) => [n.id, n]));

    this.corridors.forEach((corridor, idx) => {
      const curve = this.curves[idx];
      if (corridor.isAerial) {
        // Gondolas & searchlights disturb eagles
        let penalty = 0;
        for (const b of vegasBuildings) {
          if (b.type === 'gondola' || b.type === 'casino') penalty += 14;
        }
        corridor.integrity = Math.max(20, 100 - penalty);
        sumIntegrity += corridor.integrity;
        this.updateOverlayColor(idx, corridor.integrity);
        return;
      }

      const samples = 24;
      let penalty = 0;
      let protectedHits = 0;

      for (let s = 0; s < samples; s++) {
        const pt = curve.getPointAt(s / samples);

        // Check nearby bridges (wildlife crossings shield this segment)
        const hasBridge = bridges.some((br) => Math.hypot(br.x - pt.x, br.z - pt.z) < 22);

        // Check nearby trail edges
        for (const edge of edges) {
          const a = nodeMap.get(edge.a);
          const b = nodeMap.get(edge.b);
          if (!a || !b) continue;
          const mx = (a.x + b.x) * 0.5;
          const mz = (a.z + b.z) * 0.5;
          const d = Math.hypot(mx - pt.x, mz - pt.z);
          if (d < 10) {
            if (edge.surface === 'asphalt') {
              penalty += hasBridge ? 3.5 : 8.5;
            } else {
              if (hasBridge) {
                protectedHits++;
              } else {
                penalty += 2.2;
              }
            }
          }
        }

        // Check nearby Vegas structures
        for (const vb of vegasBuildings) {
          const d = Math.hypot(vb.x - pt.x, vb.z - pt.z);
          if (d < 34) {
            penalty += vb.type === 'casino' ? 14 : 8;
          }
        }
      }

      corridor.protectedCount = protectedHits;
      corridor.integrity = Math.max(8, Math.min(100, Math.round(100 - penalty)));
      sumIntegrity += corridor.integrity;
      this.updateOverlayColor(idx, corridor.integrity);
    });

    // Check if a bear diverts to raid a casino!
    const bearAgent = this.agents.find((a) => a.species === 'bear');
    if (bearAgent) {
      const shouldDivert = casinos.length > 0 && this.corridors[1].integrity < 85;
      bearAgent.divertingToCasino = shouldDivert;
      if (shouldDivert && !this.dumpsterBearNotified) {
        this.dumpsterBearNotified = true;
        dumpsterBearEvent = true;
      } else if (!shouldDivert) {
        this.dumpsterBearNotified = false;
      }
    }

    return {
      averageIntegrity: Math.round(sumIntegrity / this.corridors.length),
      dumpsterBearEvent
    };
  }

  private updateOverlayColor(idx: number, integrity: number): void {
    const mat = this.overlayMeshes[idx].material as THREE.MeshBasicMaterial;
    if (integrity >= 75) {
      mat.color.set('#22c55e');
    } else if (integrity >= 45) {
      mat.color.set('#f59e0b');
    } else {
      mat.color.set('#ef4444');
    }
  }

  setOverlayVisible(visible: boolean): void {
    this.overlayVisible = visible;
    this.overlayGroup.visible = visible;
  }

  isOverlayVisible(): boolean {
    return this.overlayVisible;
  }

  update(dt: number, elapsed: number, buildings: PlacedBuilding[]): void {
    const casino = buildings.find((b) => b.type === 'casino');
    const lookTarget = new THREE.Vector3();

    for (const agent of this.agents) {
      const corridor = this.corridors[agent.corridorIndex];
      const curve = this.curves[agent.corridorIndex];

      // Stress makes animals scatter faster or shy away
      const integrityFactor = corridor.integrity < 50 ? 1.35 : 1;

      if (agent.divertingToCasino && casino) {
        // Patrol circle near casino dumpsters
        const angle = elapsed * 0.55 + agent.phase;
        const tx = casino.x + Math.cos(angle) * 11;
        const tz = casino.z + Math.sin(angle) * 11;
        const ty = this.terrain.getTerrainHeight(tx, tz);
        agent.mesh.position.set(tx, ty, tz);
        const nx = casino.x + Math.cos(angle + 0.1) * 11;
        const nz = casino.z + Math.sin(angle + 0.1) * 11;
        agent.mesh.lookAt(nx, ty, nz);
      } else {
        agent.progress = (agent.progress + agent.speed * integrityFactor * dt) % 1;
        const p = curve.getPointAt(agent.progress);
        const pNext = curve.getPointAt((agent.progress + 0.015) % 1);
        const tangent = pNext.clone().sub(p).normalize();
        const right = new THREE.Vector3(-tangent.z, 0, tangent.x);

        const scatter = corridor.integrity < 45 ? 3.5 : 1;
        const x = p.x + right.x * agent.lateralOffset * scatter;
        const z = p.z + right.z * agent.lateralOffset * scatter;

        if (corridor.isAerial) {
          const soarY = p.y + Math.sin(elapsed * 0.8 + agent.phase) * 3.5;
          agent.mesh.position.set(x, soarY, z);
          lookTarget.set(pNext.x + right.x * agent.lateralOffset, soarY, pNext.z + right.z * agent.lateralOffset);
          agent.mesh.lookAt(lookTarget);
        } else {
          const y = Math.max(this.terrain.getTerrainHeight(x, z), WATER_Y + 0.05);
          const nextY = Math.max(this.terrain.getTerrainHeight(pNext.x, pNext.z), WATER_Y + 0.05);
          agent.mesh.position.set(x, y, z);
          lookTarget.set(pNext.x + right.x * agent.lateralOffset, nextY, pNext.z + right.z * agent.lateralOffset);
          agent.mesh.lookAt(lookTarget);
        }
      }

      // Limb & wing animation
      if (agent.legs.length === 4) {
        const gait = elapsed * 8 * integrityFactor + agent.phase;
        agent.legs[0].rotation.x = Math.sin(gait) * 0.45;
        agent.legs[1].rotation.x = -Math.sin(gait) * 0.45;
        agent.legs[2].rotation.x = -Math.sin(gait) * 0.45;
        agent.legs[3].rotation.x = Math.sin(gait) * 0.45;
      }
      if (agent.wings) {
        const flap = Math.sin(elapsed * 5.2 + agent.phase) * 0.45;
        agent.wings[0].rotation.z = flap;
        agent.wings[1].rotation.z = -flap;
      }
    }
  }
}
