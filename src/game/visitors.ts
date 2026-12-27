import * as THREE from 'three';
import { TerrainSystem, WATER_Y } from './terrain';
import type { PlacedBuilding, TrailEdge, TrailNode, VisitorKind } from './types';

interface SimVisitor {
  kind: VisitorKind;
  mesh: THREE.Group;
  leftLeg: THREE.Object3D;
  rightLeg: THREE.Object3D;
  headlamp?: THREE.Mesh;
  headlampLight?: THREE.PointLight;
  fromNodeId?: string;
  toNodeId?: string;
  edgeProgress: number;
  speed: number;
  phase: number;
  homeBuilding?: PlacedBuilding;
  climbProgress?: number;
  climbDir?: number;
}

export class VisitorSystem {
  readonly group = new THREE.Group();
  private readonly visitors: SimVisitor[] = [];
  private readonly litterGroup = new THREE.Group();
  private day0Peek = false;

  constructor(private readonly terrain: TerrainSystem) {
    this.group.add(this.litterGroup);
  }

  private createVisitorMesh(kind: VisitorKind): {
    mesh: THREE.Group;
    leftLeg: THREE.Object3D;
    rightLeg: THREE.Object3D;
    headlamp?: THREE.Mesh;
    headlampLight?: THREE.PointLight;
  } {
    const g = new THREE.Group();

    const jacketColors: Record<VisitorKind, string[]> = {
      hiker: ['#2563eb', '#16a34a', '#ea580c', '#0d9488'],
      climber: ['#f97316', '#eab308', '#e11d48'],
      runner: ['#06b6d4', '#84cc16', '#f43f5e'],
      tourist: ['#ec4899', '#a855f7', '#facc15', '#fb7185']
    };
    const palette = jacketColors[kind];
    const col = palette[Math.floor(Math.random() * palette.length)];

    const torso = new THREE.Mesh(
      new THREE.CapsuleGeometry(0.19, 0.32, 6, 10),
      new THREE.MeshStandardMaterial({
        color: col,
        emissive: kind === 'tourist' ? col : '#000000',
        emissiveIntensity: kind === 'tourist' ? 0.25 : 0,
        roughness: 0.68
      })
    );
    torso.position.y = 0.88;
    torso.castShadow = true;
    g.add(torso);

    const head = new THREE.Mesh(
      new THREE.SphereGeometry(0.17, 12, 10),
      new THREE.MeshStandardMaterial({ color: '#f3c6a5', roughness: 0.72 })
    );
    head.position.y = 1.32;
    head.castShadow = true;
    g.add(head);

    if (kind === 'hiker') {
      const pack = new THREE.Mesh(
        new THREE.CapsuleGeometry(0.15, 0.24, 5, 8),
        new THREE.MeshStandardMaterial({ color: '#78350f', roughness: 0.85 })
      );
      pack.position.set(0, 0.9, -0.22);
      g.add(pack);
    } else if (kind === 'climber') {
      const helmet = new THREE.Mesh(
        new THREE.SphereGeometry(0.19, 12, 8, 0, Math.PI * 2, 0, Math.PI * 0.6),
        new THREE.MeshStandardMaterial({ color: '#facc15', roughness: 0.38 })
      );
      helmet.position.y = 1.34;
      g.add(helmet);
    }

    let headlamp: THREE.Mesh | undefined;
    let headlampLight: THREE.PointLight | undefined;
    if (kind === 'runner') {
      const band = new THREE.Mesh(
        new THREE.CylinderGeometry(0.18, 0.18, 0.06, 12),
        new THREE.MeshStandardMaterial({ color: '#1e293b' })
      );
      band.position.y = 1.38;
      headlamp = new THREE.Mesh(
        new THREE.SphereGeometry(0.06, 8, 8),
        new THREE.MeshStandardMaterial({
          color: '#fef9c3',
          emissive: '#fef08a',
          emissiveIntensity: 0
        })
      );
      headlamp.position.set(0, 1.38, 0.18);
      headlampLight = new THREE.PointLight('#fef08a', 0, 11);
      headlampLight.position.set(0, 1.4, 0.5);
      g.add(band, headlamp, headlampLight);
    }

    const legGeo = new THREE.CapsuleGeometry(0.065, 0.42, 4, 8);
    legGeo.translate(0, -0.26, 0);
    const pantsMat = new THREE.MeshStandardMaterial({ color: '#334155', roughness: 0.85 });
    const leftLeg = new THREE.Mesh(legGeo, pantsMat);
    leftLeg.position.set(-0.1, 0.6, 0);
    const rightLeg = new THREE.Mesh(legGeo, pantsMat);
    rightLeg.position.set(0.1, 0.6, 0);
    g.add(leftLeg, rightLeg);

    return { mesh: g, leftLeg, rightLeg, headlamp, headlampLight };
  }

  syncPopulation(
    nodes: TrailNode[],
    edges: TrailEdge[],
    buildings: PlacedBuilding[],
    vegasIndex: number,
    trailStats: { trailMeters: number; highTrailMeters: number; hasLoop: boolean }
  ): { hikers: number; climbers: number; runners: number; tourists: number; total: number } {
    const dirtEdges = edges.filter((e) => e.surface === 'dirt');
    const trailheads = buildings.filter((b) => b.type === 'trailhead');
    const viewpoints = buildings.filter((b) => b.type === 'viewpoint');
    const crags = buildings.filter((b) => b.type === 'crag');
    const huts = buildings.filter((b) => b.type === 'hut');
    const vegasBuildings = buildings.filter((b) =>
      ['casino', 'billboard', 'parking', 'gondola', 'skywalk'].includes(b.type)
    );

    const targetHikers =
      dirtEdges.length > 0
        ? Math.min(22, 3 + trailheads.length * 4 + viewpoints.length * 2 + Math.floor(dirtEdges.length / 6))
        : 0;
    const targetClimbers = Math.min(10, crags.length * 3);
    const runnerUnlocked = huts.length > 0 || trailStats.highTrailMeters > 60 || trailStats.hasLoop;
    const targetRunners =
      runnerUnlocked && dirtEdges.length > 2 ? Math.min(10, 2 + huts.length * 3 + (trailStats.hasLoop ? 2 : 0)) : 0;
    const targetTourists = Math.min(26, vegasBuildings.length * 4 + Math.floor(vegasIndex / 10));

    this.adjustCount('hiker', targetHikers, nodes, buildings);
    this.adjustCount('climber', targetClimbers, nodes, crags);
    this.adjustCount('runner', targetRunners, nodes, buildings);
    this.adjustCount('tourist', targetTourists, nodes, vegasBuildings);

    // Litter props near Vegas zones
    this.syncLitter(vegasBuildings, vegasIndex);

    return {
      hikers: targetHikers,
      climbers: targetClimbers,
      runners: targetRunners,
      tourists: targetTourists,
      total: targetHikers + targetClimbers + targetRunners + targetTourists
    };
  }

  private syncLitter(vegasBuildings: PlacedBuilding[], vegasIndex: number): void {
    const targetLitter = vegasIndex > 22 ? Math.min(24, Math.floor((vegasIndex - 20) / 4)) : 0;
    while (this.litterGroup.children.length > targetLitter) {
      this.litterGroup.remove(this.litterGroup.children[this.litterGroup.children.length - 1]);
    }
    if (vegasBuildings.length === 0) return;

    const cupMat = new THREE.MeshStandardMaterial({ color: '#f43f5e', roughness: 0.6 });
    const cupGeo = new THREE.CylinderGeometry(0.11, 0.08, 0.24, 6);
    while (this.litterGroup.children.length < targetLitter) {
      const b = vegasBuildings[this.litterGroup.children.length % vegasBuildings.length];
      const ang = Math.random() * Math.PI * 2;
      const dist = 6 + Math.random() * 14;
      const lx = b.x + Math.cos(ang) * dist;
      const lz = b.z + Math.sin(ang) * dist;
      const ly = this.terrain.getTerrainHeight(lx, lz);
      const cup = new THREE.Mesh(cupGeo, cupMat);
      cup.position.set(lx, ly + 0.12, lz);
      cup.rotation.z = Math.random() * 1.4;
      this.litterGroup.add(cup);
    }
  }

  private adjustCount(
    kind: VisitorKind,
    target: number,
    nodes: TrailNode[],
    anchors: PlacedBuilding[]
  ): void {
    const current = this.visitors.filter((v) => v.kind === kind);
    if (current.length > target) {
      let toRemove = current.length - target;
      for (let i = this.visitors.length - 1; i >= 0 && toRemove > 0; i--) {
        if (this.visitors[i].kind === kind) {
          this.group.remove(this.visitors[i].mesh);
          this.visitors.splice(i, 1);
          toRemove--;
        }
      }
      return;
    }

    while (this.visitors.filter((v) => v.kind === kind).length < target) {
      const built = this.createVisitorMesh(kind);
      const anchor = anchors.length > 0 ? anchors[Math.floor(Math.random() * anchors.length)] : undefined;
      const startNode = nodes.length > 0 ? nodes[Math.floor(Math.random() * nodes.length)] : undefined;

      const sim: SimVisitor = {
        kind,
        mesh: built.mesh,
        leftLeg: built.leftLeg,
        rightLeg: built.rightLeg,
        headlamp: built.headlamp,
        headlampLight: built.headlampLight,
        fromNodeId: startNode?.id,
        toNodeId: startNode?.id,
        edgeProgress: Math.random(),
        speed: kind === 'runner' ? 5.6 : kind === 'tourist' ? 2.5 : 3.2,
        phase: Math.random() * Math.PI * 2,
        homeBuilding: anchor,
        climbProgress: Math.random(),
        climbDir: 1
      };

      if (anchor) {
        built.mesh.position.set(anchor.x, anchor.y, anchor.z);
      } else if (startNode) {
        built.mesh.position.set(startNode.x, startNode.y, startNode.z);
      }

      this.visitors.push(sim);
      this.group.add(built.mesh);
    }
  }

  update(
    dt: number,
    elapsed: number,
    nodes: TrailNode[],
    edges: TrailEdge[],
    buildings: PlacedBuilding[],
    isNight: boolean
  ): void {
    if (this.day0Peek) return;

    const nodeMap = new Map(nodes.map((n) => [n.id, n]));
    const dirtAdj = new Map<string, Array<{ to: string; edge: TrailEdge }>>();
    for (const e of edges) {
      if (e.surface !== 'dirt') continue;
      if (!dirtAdj.has(e.a)) dirtAdj.set(e.a, []);
      if (!dirtAdj.has(e.b)) dirtAdj.set(e.b, []);
      dirtAdj.get(e.a)!.push({ to: e.b, edge: e });
      dirtAdj.get(e.b)!.push({ to: e.a, edge: e });
    }

    const crags = buildings.filter((b) => b.type === 'crag');
    const vegasBlds = buildings.filter((b) =>
      ['casino', 'billboard', 'parking', 'gondola', 'skywalk'].includes(b.type)
    );

    for (const v of this.visitors) {
      if (v.kind === 'climber') {
        const crag = v.homeBuilding && crags.includes(v.homeBuilding) ? v.homeBuilding : crags[0];
        if (crag && crag.cliffAnchor) {
          v.climbProgress = (v.climbProgress ?? 0) + dt * 0.16 * (v.climbDir ?? 1);
          if (v.climbProgress > 1) {
            v.climbProgress = 1;
            v.climbDir = -1;
          } else if (v.climbProgress < 0) {
            v.climbProgress = 0;
            v.climbDir = 1;
          }
          const t = v.climbProgress;
          const x = crag.x + (crag.cliffAnchor[0] - crag.x) * t;
          const y = crag.y + (crag.cliffAnchor[1] - crag.y) * t;
          const z = crag.z + (crag.cliffAnchor[2] - crag.z) * t;
          v.mesh.position.set(x, y, z);
          v.mesh.lookAt(crag.cliffAnchor[0], crag.cliffAnchor[1], crag.cliffAnchor[2]);
          const climbSwing = Math.sin(elapsed * 7 + v.phase) * 0.55;
          v.leftLeg.rotation.x = climbSwing;
          v.rightLeg.rotation.x = -climbSwing;
        }
        continue;
      }

      if (v.kind === 'tourist') {
        const hub = v.homeBuilding && vegasBlds.includes(v.homeBuilding) ? v.homeBuilding : vegasBlds[0];
        if (hub) {
          const ang = elapsed * 0.45 + v.phase;
          const rad = 6 + (v.phase % 1) * 7;
          const tx = hub.x + Math.cos(ang) * rad;
          const tz = hub.z + Math.sin(ang) * rad;
          const ty = Math.max(this.terrain.getTerrainHeight(tx, tz), WATER_Y + 0.15);
          v.mesh.position.set(tx, ty, tz);
          v.mesh.lookAt(
            hub.x + Math.cos(ang + 0.1) * rad,
            ty,
            hub.z + Math.sin(ang + 0.1) * rad
          );
          const stride = Math.sin(elapsed * 7 + v.phase) * 0.45;
          v.leftLeg.rotation.x = stride;
          v.rightLeg.rotation.x = -stride;
        }
        continue;
      }

      // Hikers & Ultra-Runners follow connected dirt trail graph
      if (nodes.length === 0 || dirtAdj.size === 0) continue;

      if (!v.fromNodeId || !v.toNodeId || !nodeMap.has(v.fromNodeId) || !nodeMap.has(v.toNodeId)) {
        const keys = Array.from(dirtAdj.keys());
        const pick = keys[Math.floor(Math.random() * keys.length)];
        const choices = dirtAdj.get(pick) ?? [];
        if (choices.length === 0) continue;
        v.fromNodeId = pick;
        v.toNodeId = choices[Math.floor(Math.random() * choices.length)].to;
        v.edgeProgress = 0;
      }

      const a = nodeMap.get(v.fromNodeId)!;
      const b = nodeMap.get(v.toNodeId)!;
      const segLen = Math.max(1, Math.hypot(b.x - a.x, b.z - a.z));
      const slopePenalty = Math.abs(b.y - a.y) / segLen > 0.35 ? 0.65 : 1;

      v.edgeProgress += ((v.speed * slopePenalty) / segLen) * dt;
      if (v.edgeProgress >= 1) {
        const nextChoices = dirtAdj.get(v.toNodeId) ?? [];
        const prevId = v.fromNodeId;
        v.fromNodeId = v.toNodeId;
        const forward = nextChoices.filter((c) => c.to !== prevId);
        const picked =
          forward.length > 0
            ? forward[Math.floor(Math.random() * forward.length)]
            : nextChoices[Math.floor(Math.random() * nextChoices.length)];
        if (picked) {
          v.toNodeId = picked.to;
        }
        v.edgeProgress = 0;
      }

      const na = nodeMap.get(v.fromNodeId)!;
      const nb = nodeMap.get(v.toNodeId)!;
      const px = na.x + (nb.x - na.x) * v.edgeProgress;
      const pz = na.z + (nb.z - na.z) * v.edgeProgress;
      const py = Math.max(this.terrain.getTerrainHeight(px, pz), WATER_Y + 0.15);

      v.mesh.position.set(px, py, pz);
      v.mesh.lookAt(nb.x, py, nb.z);

      const strideFreq = v.kind === 'runner' ? 14 : 7.5;
      const strideAmp = v.kind === 'runner' ? 0.72 : 0.45;
      v.leftLeg.rotation.x = Math.sin(elapsed * strideFreq + v.phase) * strideAmp;
      v.rightLeg.rotation.x = -Math.sin(elapsed * strideFreq + v.phase) * strideAmp;

      if (v.headlamp && v.headlampLight) {
        (v.headlamp.material as THREE.MeshStandardMaterial).emissiveIntensity = isNight ? 3.0 : 0;
        v.headlampLight.intensity = isNight ? 3.2 : 0;
      }
    }
  }

  setDay0Peek(enabled: boolean): void {
    this.day0Peek = enabled;
    this.group.visible = !enabled;
  }

  clearAll(): void {
    for (const v of this.visitors) {
      this.group.remove(v.mesh);
    }
    this.visitors.length = 0;
    while (this.litterGroup.children.length > 0) {
      this.litterGroup.remove(this.litterGroup.children[this.litterGroup.children.length - 1]);
    }
  }
}
