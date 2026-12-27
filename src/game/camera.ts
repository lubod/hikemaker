import * as THREE from 'three';
import { TerrainSystem, WATER_Y } from './terrain';
import type { CameraMode } from './types';

function clamp(v: number, min: number, max: number): number {
  return Math.max(min, Math.min(max, v));
}

export class DualCameraController {
  mode: CameraMode = 'first-person';
  readonly playerPos = new THREE.Vector3(0, 12, 92);

  private yaw = 0; // 0 looks north (-Z)
  private pitch = -0.04;
  private velY = 0;
  private onGround = true;
  private walkBob = 0;
  private stepAccum = 0;

  // Architect orbit state
  private orbitTarget = new THREE.Vector3(0, 14, 16);
  private orbitYaw = 0.25;
  private orbitPitch = 0.68;
  private orbitDist = 96;

  // Smooth transition state
  private transitioning = false;
  private transT = 0;
  private transStartPos = new THREE.Vector3();
  private transStartQuat = new THREE.Quaternion();
  private transEndPos = new THREE.Vector3();
  private transEndQuat = new THREE.Quaternion();

  private readonly keys = new Set<string>();
  private draggingLook = false;
  private draggingOrbit = false;
  private lastPointerX = 0;
  private lastPointerY = 0;

  constructor(
    readonly camera: THREE.PerspectiveCamera,
    private readonly domElement: HTMLElement,
    private readonly terrain: TerrainSystem,
    private readonly onFootstep: () => void,
    private readonly onPointerLockChange: (locked: boolean) => void
  ) {
    this.resetPlayerSpawn();
    this.bindEvents();
  }

  resetPlayerSpawn(): void {
    const startY = this.terrain.getTerrainHeight(18, 92);
    this.playerPos.set(18, startY + 1.75, 92);
    this.yaw = 0.14;
    this.pitch = 0.04;
    this.velY = 0;
    this.orbitTarget.set(0, 14, 16);
    this.orbitYaw = 0.22;
    this.orbitPitch = 0.66;
    this.orbitDist = 96;
    this.syncCameraImmediate();
  }

  private syncCameraImmediate(): void {
    if (this.mode === 'first-person') {
      this.camera.position.copy(this.playerPos);
      this.camera.rotation.order = 'YXZ';
      this.camera.rotation.y = this.yaw;
      this.camera.rotation.x = this.pitch;
      this.camera.rotation.z = 0;
    } else {
      const pos = this.computeOrbitPosition();
      this.camera.position.copy(pos);
      this.camera.lookAt(this.orbitTarget);
    }
  }

  private computeOrbitPosition(): THREE.Vector3 {
    const horiz = Math.cos(this.orbitPitch) * this.orbitDist;
    const vert = Math.sin(this.orbitPitch) * this.orbitDist;
    const x = this.orbitTarget.x + Math.sin(this.orbitYaw) * horiz;
    const z = this.orbitTarget.z + Math.cos(this.orbitYaw) * horiz;
    const y = Math.max(this.orbitTarget.y + vert, this.terrain.getTerrainHeight(x, z) + 5);
    return new THREE.Vector3(x, y, z);
  }

  setMode(next: CameraMode): void {
    if (this.mode === next) return;
    this.mode = next;

    if (next === 'architect') {
      if (document.pointerLockElement === this.domElement) {
        document.exitPointerLock();
      }
      // Center orbit near player's forward look area
      const lookDir = new THREE.Vector3(-Math.sin(this.yaw), 0, -Math.cos(this.yaw));
      this.orbitTarget.set(
        clamp(this.playerPos.x + lookDir.x * 26, -120, 120),
        this.terrain.getTerrainHeight(this.playerPos.x, this.playerPos.z) + 4,
        clamp(this.playerPos.z + lookDir.z * 26, -120, 120)
      );
      this.orbitYaw = this.yaw;
      this.orbitPitch = 0.64;
      this.orbitDist = 82;
    }

    this.transStartPos.copy(this.camera.position);
    this.transStartQuat.copy(this.camera.quaternion);

    if (next === 'first-person') {
      this.transEndPos.copy(this.playerPos);
      const e = new THREE.Euler(this.pitch, this.yaw, 0, 'YXZ');
      this.transEndQuat.setFromEuler(e);
    } else {
      this.transEndPos.copy(this.computeOrbitPosition());
      const m = new THREE.Matrix4().lookAt(this.transEndPos, this.orbitTarget, new THREE.Vector3(0, 1, 0));
      this.transEndQuat.setFromRotationMatrix(m);
    }

    this.transT = 0;
    this.transitioning = true;
  }

  isPointerLocked(): boolean {
    return document.pointerLockElement === this.domElement;
  }

  requestPointerLock(): void {
    if (this.mode !== 'first-person') return;
    try {
      const maybePromise = this.domElement.requestPointerLock?.() as unknown as Promise<void> | undefined;
      maybePromise?.catch?.(() => {});
    } catch {
      // Ignore pointer lock rejection in restricted contexts
    }
  }

  private bindEvents(): void {
    window.addEventListener('keydown', (e) => {
      if (document.querySelector('dialog[open]')) return;
      this.keys.add(e.code);
    });
    window.addEventListener('keyup', (e) => {
      this.keys.delete(e.code);
    });
    window.addEventListener('blur', () => {
      this.keys.clear();
      this.draggingLook = false;
      this.draggingOrbit = false;
    });

    document.addEventListener('pointerlockchange', () => {
      this.onPointerLockChange(this.isPointerLocked());
    });

    this.domElement.addEventListener('pointerdown', (e) => {
      if (this.mode === 'first-person') {
        if (e.button === 2) {
          this.draggingLook = true;
          this.lastPointerX = e.clientX;
          this.lastPointerY = e.clientY;
        }
      } else if (e.button === 2 || e.button === 1) {
        this.draggingOrbit = true;
        this.lastPointerX = e.clientX;
        this.lastPointerY = e.clientY;
      }
    });

    window.addEventListener('pointermove', (e) => {
      if (this.mode === 'first-person') {
        if (this.isPointerLocked()) {
          this.yaw -= e.movementX * 0.0022;
          this.pitch = clamp(this.pitch - e.movementY * 0.002, -1.28, 1.28);
        } else if (this.draggingLook) {
          const dx = e.clientX - this.lastPointerX;
          const dy = e.clientY - this.lastPointerY;
          this.lastPointerX = e.clientX;
          this.lastPointerY = e.clientY;
          this.yaw -= dx * 0.004;
          this.pitch = clamp(this.pitch - dy * 0.004, -1.28, 1.28);
        }
      } else if (this.draggingOrbit) {
        const dx = e.clientX - this.lastPointerX;
        const dy = e.clientY - this.lastPointerY;
        this.lastPointerX = e.clientX;
        this.lastPointerY = e.clientY;
        this.orbitYaw -= dx * 0.0055;
        this.orbitPitch = clamp(this.orbitPitch + dy * 0.0045, 0.24, 1.38);
      }
    });

    window.addEventListener('pointerup', () => {
      this.draggingLook = false;
      this.draggingOrbit = false;
    });

    this.domElement.addEventListener('contextmenu', (e) => e.preventDefault());

    this.domElement.addEventListener(
      'wheel',
      (e) => {
        if (this.mode !== 'architect') return;
        e.preventDefault();
        this.orbitDist = clamp(this.orbitDist + e.deltaY * 0.09, 22, 195);
      },
      { passive: false }
    );
  }

  getHeadingCardinal(): string {
    const deg = (((-this.yaw * 180) / Math.PI) % 360 + 360) % 360;
    const dirs = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
    return dirs[Math.round(deg / 45) % 8];
  }

  update(dt: number): { movedDistance: number } {
    if (this.transitioning) {
      this.transT = Math.min(1, this.transT + dt * 2.1);
      const ease = 1 - Math.pow(1 - this.transT, 3);
      this.camera.position.lerpVectors(this.transStartPos, this.transEndPos, ease);
      this.camera.quaternion.slerpQuaternions(this.transStartQuat, this.transEndQuat, ease);
      if (this.transT >= 1) {
        this.transitioning = false;
        this.syncCameraImmediate();
      }
      return { movedDistance: 0 };
    }

    if (this.mode === 'first-person') {
      return this.updateFirstPerson(dt);
    }
    this.updateArchitect(dt);
    return { movedDistance: 0 };
  }

  private updateFirstPerson(dt: number): { movedDistance: number } {
    // Keyboard look fallback (Q/E and Left/Right arrows)
    if (this.keys.has('KeyQ') || this.keys.has('ArrowLeft')) this.yaw += dt * 1.9;
    if (this.keys.has('KeyE') || this.keys.has('ArrowRight')) this.yaw -= dt * 1.9;
    if (this.keys.has('ArrowUp')) this.pitch = clamp(this.pitch + dt * 1.2, -1.28, 1.28);
    if (this.keys.has('ArrowDown')) this.pitch = clamp(this.pitch - dt * 1.2, -1.28, 1.28);

    const forward = new THREE.Vector3(-Math.sin(this.yaw), 0, -Math.cos(this.yaw));
    const right = new THREE.Vector3(Math.cos(this.yaw), 0, -Math.sin(this.yaw));
    const move = new THREE.Vector3();

    if (this.keys.has('KeyW')) move.add(forward);
    if (this.keys.has('KeyS')) move.sub(forward);
    if (this.keys.has('KeyD')) move.add(right);
    if (this.keys.has('KeyA')) move.sub(right);

    let movedDistance = 0;
    const sprinting = this.keys.has('ShiftLeft') || this.keys.has('ShiftRight');

    if (move.lengthSq() > 0) {
      move.normalize();
      const slopeDeg = this.terrain.getTerrainSlopeDeg(this.playerPos.x, this.playerPos.z);
      const slopeFactor = slopeDeg > 36 ? 0.55 : slopeDeg > 24 ? 0.78 : 1.0;
      const speed = (sprinting ? 14.5 : 8.5) * slopeFactor;

      const prevX = this.playerPos.x;
      const prevZ = this.playerPos.z;
      this.playerPos.x = clamp(this.playerPos.x + move.x * speed * dt, -148, 148);
      this.playerPos.z = clamp(this.playerPos.z + move.z * speed * dt, -148, 148);
      movedDistance = Math.hypot(this.playerPos.x - prevX, this.playerPos.z - prevZ);

      if (this.onGround) {
        this.walkBob += dt * (sprinting ? 13 : 9);
        this.stepAccum += movedDistance;
        if (this.stepAccum > 2.35) {
          this.stepAccum = 0;
          this.onFootstep();
        }
      }
    }

    const groundY = Math.max(this.terrain.getTerrainHeight(this.playerPos.x, this.playerPos.z), WATER_Y - 0.35);
    const eyeMin = groundY + 1.75;

    if (this.keys.has('Space') && this.onGround) {
      this.velY = 8.4;
      this.onGround = false;
    }

    this.velY -= 21 * dt;
    this.playerPos.y += this.velY * dt;

    if (this.playerPos.y <= eyeMin) {
      this.playerPos.y = eyeMin;
      this.velY = 0;
      this.onGround = true;
    }

    const bobY = this.onGround && movedDistance > 0.001 ? Math.sin(this.walkBob) * 0.065 : 0;
    this.camera.position.set(this.playerPos.x, this.playerPos.y + bobY, this.playerPos.z);
    this.camera.rotation.order = 'YXZ';
    this.camera.rotation.y = this.yaw;
    this.camera.rotation.x = this.pitch;
    this.camera.rotation.z = 0;

    return { movedDistance };
  }

  private updateArchitect(dt: number): void {
    const forward = new THREE.Vector3(-Math.sin(this.orbitYaw), 0, -Math.cos(this.orbitYaw));
    const right = new THREE.Vector3(Math.cos(this.orbitYaw), 0, -Math.sin(this.orbitYaw));
    const pan = new THREE.Vector3();

    if (this.keys.has('KeyW') || this.keys.has('ArrowUp')) pan.add(forward);
    if (this.keys.has('KeyS') || this.keys.has('ArrowDown')) pan.sub(forward);
    if (this.keys.has('KeyD') || this.keys.has('ArrowRight')) pan.add(right);
    if (this.keys.has('KeyA') || this.keys.has('ArrowLeft')) pan.sub(right);
    if (this.keys.has('KeyQ')) this.orbitYaw += dt * 1.5;
    if (this.keys.has('KeyE')) this.orbitYaw -= dt * 1.5;

    if (pan.lengthSq() > 0) {
      pan.normalize();
      const speed = Math.max(24, this.orbitDist * 0.65);
      this.orbitTarget.x = clamp(this.orbitTarget.x + pan.x * speed * dt, -140, 140);
      this.orbitTarget.z = clamp(this.orbitTarget.z + pan.z * speed * dt, -140, 140);
    }

    const targetGround = this.terrain.getTerrainHeight(this.orbitTarget.x, this.orbitTarget.z);
    this.orbitTarget.y += (targetGround + 3 - this.orbitTarget.y) * Math.min(1, dt * 6);

    const camPos = this.computeOrbitPosition();
    this.camera.position.copy(camPos);
    this.camera.lookAt(this.orbitTarget);
  }
}
