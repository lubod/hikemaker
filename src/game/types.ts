export type CameraMode = 'first-person' | 'architect';

export type BuildingCategory = 'eco' | 'vegas';

export type BuildingId =
  | 'trailhead'
  | 'bridge'
  | 'viewpoint'
  | 'crag'
  | 'hut'
  | 'casino'
  | 'billboard'
  | 'parking'
  | 'gondola'
  | 'skywalk';

export type ToolId =
  | 'explore'
  | 'trail-dirt'
  | 'trail-asphalt'
  | 'demolish'
  | BuildingId;

export type TrailSurface = 'dirt' | 'asphalt';

export type TrailGrade = 'green' | 'blue' | 'red' | 'black';

export interface BuildingDefinition {
  id: BuildingId;
  name: string;
  shortName: string;
  category: BuildingCategory;
  cost: number;
  footprintRadius: number;
  clearRadius: number;
  incomePerTick: number;
  natureImpact: number;
  vegasImpact: number;
  description: string;
}

export interface Landmark {
  id: string;
  name: string;
  subtitle: string;
  x: number;
  y: number;
  z: number;
  discoverRadius: number;
  reward: number;
  discovered: boolean;
}

export type AnimalSpecies = 'deer' | 'bear' | 'goat' | 'eagle';

export interface WildlifeCorridor {
  id: string;
  name: string;
  species: AnimalSpecies;
  points: Array<[number, number]>;
  isAerial?: boolean;
  integrity: number; // 0 - 100
  protectedCount: number;
  alertSent?: boolean;
}

export interface TrailNode {
  id: string;
  x: number;
  y: number;
  z: number;
}

export interface TrailEdge {
  id: string;
  a: string;
  b: string;
  surface: TrailSurface;
  grade: TrailGrade;
  slopeDeg: number;
  length: number;
}

export interface PlacedBuilding {
  id: string;
  type: BuildingId;
  x: number;
  y: number;
  z: number;
  rotation: number;
  scenicScore?: number;
  upperPoint?: [number, number, number];
  cliffAnchor?: [number, number, number];
}

export type VisitorKind = 'hiker' | 'climber' | 'runner' | 'tourist';

export interface ParkMetrics {
  budget: number;
  incomeRate: number;
  natureHealth: number;      // 0 - 100
  vegasIndex: number;        // 0 - 100
  wildlifeIntegrity: number; // 0 - 100
  parkTitle: string;
  discoveredCount: number;
  totalLandmarks: number;
  trailMeters: number;
  roadMeters: number;
  hasLoop: boolean;
  visitors: {
    hikers: number;
    climbers: number;
    runners: number;
    tourists: number;
    total: number;
  };
}

export interface ToastMessage {
  id: number;
  title: string;
  detail: string;
  tone: 'eco' | 'vegas' | 'discovery' | 'warning';
}

export interface SaveData {
  version: number;
  budget: number;
  timeOfDay: number;
  discoveredIds: string[];
  nodes: TrailNode[];
  edges: TrailEdge[];
  buildings: PlacedBuilding[];
}
