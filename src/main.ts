import './styles/main.css';
import { HikeMakerEngine } from './game/engine';
import { HUDController } from './ui/hud';

const canvas = document.getElementById('game-canvas') as HTMLCanvasElement;
const hudRoot = document.getElementById('hud-root') as HTMLElement;

const hud = new HUDController(hudRoot);

const engine = new HikeMakerEngine(canvas, {
  onMetrics: (metrics) => hud.updateMetrics(metrics),
  onToast: (toast) => hud.pushToast(toast),
  onModeChange: (mode) => hud.updateMode(mode),
  onToolChange: (tool) => hud.updateTool(tool),
  onPointerLockChange: (locked) => hud.updatePointerLock(locked),
  onBlazeChange: (enabled) => hud.updateBlaze(enabled),
  onHudTick: (info) => hud.updateTick(info)
});

hud.attachEngine(engine);
hud.updateMode('first-person');
hud.updateTool('trail-dirt');

// Expose debug handle for inspection
(window as unknown as { __hikemaker?: HikeMakerEngine }).__hikemaker = engine;
