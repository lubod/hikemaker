import * as THREE from 'three';
import { NatureSystem } from './nature';
import { TerrainSystem, WATER_Y } from './terrain';
import type { TrailEdge, TrailGrade, TrailNode, TrailSurface } from './types';

export const DIRT_STEP_COST = 15;
export const ASPHALT_STEP_COST = 40;
const SNAP_RADIUS = 8.0;
const SEGMENT_TARGET = 4.5;

const GRADE_COLORS: Record<TrailGrade, string> = {
  green: '#22c55e',
  blue: '#38bdf8',
  red: '#ef4444',
  black: '#1f2937'
};

export class TrailSystem {
  readonly group = new THREE.Group();
  nodes: TrailNode[] = [];
  edges: TrailEdge[] = [];

  private readonly edgeProps = new Map<string, THREE.Object3D>();
  private readonly nightLamps: THREE.MeshStandardMaterial[] = [];
  private nextId = 1;
  private day0Peek = false;

  constructor(
    private readonly terrain: TerrainSystem,
    private readonly nature: NatureSystem
  ) {}

  private makeId(prefix: string): string {
    return `${prefix}-${this.nextId++}`;
  }

  private findOrCreateNode(x: number, z: number): { node: TrailNode; created: boolean } {
    let best: TrailNode | null = null;
    let bestDist = SNAP_RADIUS;
    for (const n of this.nodes) {
      const d = Math.hypot(n.x - x, n.z - z);
      if (d < bestDist) {
        bestDist = d;
        best = n;
      }
    }
    if (best) return { node: best, created: false };

    const y = Math.max(this.terrain.getTerrainHeight(x, z), WATER_Y + 0.15);
    const node: TrailNode = { id: this.makeId('tn'), x, y, z };
    this.nodes.push(node);
    return { node, created: true };
  }

  private computeGrade(a: TrailNode, b: TrailNode, len: number): { grade: TrailGrade; slopeDeg: number } {
    const dy = Math.abs(b.y - a.y);
    const slopeDeg = (Math.atan2(dy, Math.max(0.5, len)) * 180) / Math.PI;
    if (slopeDeg < 14) return { grade: 'green', slopeDeg };
    if (slopeDeg < 24) return { grade: 'blue', slopeDeg };
    if (slopeDeg < 35) return { grade: 'red', slopeDeg };
    return { grade: 'black', slopeDeg };
  }

  addPathSegment(
    x1: number,
    z1: number,
    x2: number,
    z2: number,
    surface: TrailSurface,
    budget: number
  ): { spent: number; addedEdges: TrailEdge[]; blockedByWater: boolean } {
    const dist = Math.hypot(x2 - x1, z2 - z1);
    if (dist < 2.2) return { spent: 0, addedEdges: [], blockedByWater: false };

    const steps = Math.max(1, Math.round(dist / SEGMENT_TARGET));
    const unitCost = surface === 'dirt' ? DIRT_STEP_COST : ASPHALT_STEP_COST;
    const addedEdges: TrailEdge[] = [];
    let spent = 0;
    let blockedByWater = false;

    let prev = this.findOrCreateNode(x1, z1).node;

    for (let s = 1; s <= steps; s++) {
      if (budget - spent < unitCost) break;
      const t = s / steps;
      const px = x1 + (x2 - x1) * t;
      const pz = z1 + (z2 - z1) * t;

      // Avoid painting deep underwater unless near shoreline
      if (this.terrain.isWaterAt(px, pz)) {
        blockedByWater = true;
        continue;
      }

      const { node: next } = this.findOrCreateNode(px, pz);
      if (next.id === prev.id) continue;

      const duplicate = this.edges.some(
        (e) => (e.a === prev.id && e.b === next.id) || (e.a === next.id && e.b === prev.id)
      );
      if (duplicate) {
        prev = next;
        continue;
      }

      const len = Math.hypot(next.x - prev.x, next.z - prev.z);
      const { grade, slopeDeg } = this.computeGrade(prev, next, len);
      const edge: TrailEdge = {
        id: this.makeId('te'),
        a: prev.id,
        b: next.id,
        surface,
        grade,
        slopeDeg,
        length: len
      };

      this.edges.push(edge);
      this.applyEdgeToWorld(edge, prev, next);
      addedEdges.push(edge);
      spent += unitCost;
      prev = next;
    }

    return { spent, addedEdges, blockedByWater };
  }

  private applyEdgeToWorld(edge: TrailEdge, a: TrailNode, b: TrailNode): void {
    const samples = 4;
    const radius = edge.surface === 'dirt' ? 2.1 : 3.2;
    const clearRad = edge.surface === 'dirt' ? 2.5 : 4.2;

    for (let i = 0; i <= samples; i++) {
      const t = i / samples;
      const sx = a.x + (b.x - a.x) * t;
      const sz = a.z + (b.z - a.z) * t;
      const sy = a.y + (b.y - a.y) * t;
      this.terrain.paintSurface(
        sx,
        sz,
        radius,
        edge.surface === 'dirt' ? 2 : 3,
        edge.surface === 'asphalt' ? sy : undefined
      );
      this.nature.clearNatureInRadius(sx, sz, clearRad, edge.id);
    }

    this.buildEdgeProp(edge, a, b);
  }

  private buildEdgeProp(edge: TrailEdge, a: TrailNode, b: TrailNode): void {
    const holder = new THREE.Group();
    const mx = (a.x + b.x) * 0.5;
    const mz = (a.z + b.z) * 0.5;
    const my = this.terrain.getTerrainHeight(mx, mz);
    const angle = Math.atan2(b.x - a.x, b.z - a.z);

    if (edge.surface === 'dirt') {
      // Wooden trail blaze post or alpine rock cairn with difficulty band
      const post = new THREE.Mesh(
        new THREE.CylinderGeometry(0.08, 0.1, 0.95, 6),
        new THREE.MeshStandardMaterial({ color: '#6b492b', roughness: 0.9 })
      );
      post.position.set(mx + Math.cos(angle) * 1.45, my + 0.45, mz - Math.sin(angle) * 1.45);
      post.castShadow = true;

      const band = new THREE.Mesh(
        new THREE.CylinderGeometry(0.095, 0.095, 0.18, 6),
        new THREE.MeshStandardMaterial({
          color: GRADE_COLORS[edge.grade],
          emissive: GRADE_COLORS[edge.grade],
          emissiveIntensity: 0.2,
          roughness: 0.6
        })
      );
      band.position.copy(post.position);
      band.position.y += 0.28;
      holder.add(post, band);
    } else {
      // Asphalt road dashed yellow centerline + occasional Vegas streetlamp
      const dash = new THREE.Mesh(
        new THREE.BoxGeometry(0.24, 0.08, Math.max(1.4, edge.length * 0.52)),
        new THREE.MeshStandardMaterial({ color: '#facc15', roughness: 0.5 })
      );
      dash.position.set(mx, my + 0.07, mz);
      dash.rotation.y = angle;
      holder.add(dash);

      if (this.edges.length % 2 === 0) {
        const pole = new THREE.Mesh(
          new THREE.CylinderGeometry(0.08, 0.11, 3.8, 6),
          new THREE.MeshStandardMaterial({ color: '#334155', metalness: 0.5, roughness: 0.4 })
        );
        const sideX = mx + Math.cos(angle) * 2.4;
        const sideZ = mz - Math.sin(angle) * 2.4;
        const sideY = this.terrain.getTerrainHeight(sideX, sideZ);
        pole.position.set(sideX, sideY + 1.9, sideZ);
        pole.castShadow = true;

        const lampMat = new THREE.MeshStandardMaterial({
          color: '#fef08a',
          emissive: '#fbbf24',
          emissiveIntensity: 0.4
        });
        this.nightLamps.push(lampMat);
        const lamp = new THREE.Mesh(new THREE.SphereGeometry(0.26, 8, 8), lampMat);
        lamp.position.set(sideX, sideY + 3.85, sideZ);
        holder.add(pole, lamp);
      }
    }

    this.edgeProps.set(edge.id, holder);
    this.group.add(holder);
  }

  demolishNear(x: number, z: number, radius = 7.5): boolean {
    const nodeMap = new Map(this.nodes.map((n) => [n.id, n]));
    let removed = false;

    const remaining: TrailEdge[] = [];
    for (const edge of this.edges) {
      const a = nodeMap.get(edge.a);
      const b = nodeMap.get(edge.b);
      if (!a || !b) continue;
      const mx = (a.x + b.x) * 0.5;
      const mz = (a.z + b.z) * 0.5;
      if (Math.hypot(mx - x, mz - z) <= radius) {
        const prop = this.edgeProps.get(edge.id);
        if (prop) {
          this.group.remove(prop);
          this.edgeProps.delete(edge.id);
        }
        this.nature.restoreNatureForReason(edge.id);
        removed = true;
      } else {
        remaining.push(edge);
      }
    }

    if (!removed) return false;
    this.edges = remaining;

    // Prune orphan nodes
    const usedIds = new Set<string>();
    for (const e of this.edges) {
      usedIds.add(e.a);
      usedIds.add(e.b);
    }
    this.nodes = this.nodes.filter((n) => usedIds.has(n.id));

    // Re-paint terrain surfaces cleanly from remaining edges
    this.terrain.clearPlayerSurfaces();
    const mapAfter = new Map(this.nodes.map((n) => [n.id, n]));
    for (const e of this.edges) {
      const a = mapAfter.get(e.a);
      const b = mapAfter.get(e.b);
      if (!a || !b) continue;
      const rad = e.surface === 'dirt' ? 2.1 : 3.2;
      for (let i = 0; i <= 4; i++) {
        const t = i / 4;
        const sx = a.x + (b.x - a.x) * t;
        const sz = a.z + (b.z - a.z) * t;
        const sy = a.y + (b.y - a.y) * t;
        this.terrain.paintSurface(sx, sz, rad, e.surface === 'dirt' ? 2 : 3, e.surface === 'asphalt' ? sy : undefined);
      }
    }

    return true;
  }

  getStats(): { trailMeters: number; roadMeters: number; highTrailMeters: number; hasLoop: boolean } {
    let trailMeters = 0;
    let roadMeters = 0;
    let highTrailMeters = 0;
    const nodeMap = new Map(this.nodes.map((n) => [n.id, n]));
    const deg = new Map<string, number>();

    for (const e of this.edges) {
      if (e.surface === 'dirt') {
        trailMeters += e.length;
        const a = nodeMap.get(e.a);
        const b = nodeMap.get(e.b);
        if (a && b && (a.y > 30 || b.y > 30)) {
          highTrailMeters += e.length;
        }
      } else {
        roadMeters += e.length;
      }
      deg.set(e.a, (deg.get(e.a) ?? 0) + 1);
      deg.set(e.b, (deg.get(e.b) ?? 0) + 1);
    }

    // Simple loop / circuit heuristic: connected edges > nodes (cycles exist)
    const hasLoop = this.edges.length >= 6 && this.edges.length >= this.nodes.length;

    return {
      trailMeters: Math.round(trailMeters),
      roadMeters: Math.round(roadMeters),
      highTrailMeters: Math.round(highTrailMeters),
      hasLoop
    };
  }

  updateAtmosphere(isNight: boolean): void {
    for (const mat of this.nightLamps) {
      mat.emissiveIntensity = isNight ? 2.1 : 0.25;
    }
  }

  setDay0Peek(enabled: boolean): void {
    this.day0Peek = enabled;
    this.group.visible = !enabled;
  }

  isDay0Peek(): boolean {
    return this.day0Peek;
  }

  clearAll(): void {
    for (const prop of this.edgeProps.values()) {
      this.group.remove(prop);
    }
    this.edgeProps.clear();
    this.nightLamps.length = 0;
    this.nodes = [];
    this.edges = [];
  }

  exportData(): { nodes: TrailNode[]; edges: TrailEdge[] } {
    return {
      nodes: this.nodes.map((n) => ({ ...n })),
      edges: this.edges.map((e) => ({ ...e }))
    };
  }

  importData(nodes: TrailNode[], edges: TrailEdge[]): void {
    this.clearAll();
    this.nodes = nodes.map((n) => ({ ...n }));
    this.edges = edges.map((e) => ({ ...e }));
    const nodeMap = new Map(this.nodes.map((n) => [n.id, n]));
    for (const e of this.edges) {
      const a = nodeMap.get(e.a);
      const b = nodeMap.get(e.b);
      if (a && b) this.applyEdgeToWorld(e, a, b);
    }
    this.nextId = Math.max(this.nextId, this.nodes.length + this.edges.length + 10);
  }
}
