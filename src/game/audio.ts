import * as THREE from 'three';
import { WATERFALL_POS } from './terrain';

export class SoundscapeAudio {
  private ctx: AudioContext | null = null;
  private masterGain: GainNode | null = null;
  private waterfallGain: GainNode | null = null;
  private windGain: GainNode | null = null;
  private muted = false;
  private initialized = false;
  private birdCooldown = 2.0;

  isMuted(): boolean {
    return this.muted;
  }

  toggleMute(): boolean {
    this.muted = !this.muted;
    if (this.masterGain && this.ctx) {
      this.masterGain.gain.setTargetAtTime(this.muted ? 0 : 0.42, this.ctx.currentTime, 0.08);
    }
    return this.muted;
  }

  unlock(): void {
    if (this.initialized) {
      if (this.ctx && this.ctx.state === 'suspended') {
        void this.ctx.resume();
      }
      return;
    }
    const AudioCtx = window.AudioContext || (window as unknown as { webkitAudioContext: typeof AudioContext }).webkitAudioContext;
    if (!AudioCtx) return;

    this.ctx = new AudioCtx();
    this.masterGain = this.ctx.createGain();
    this.masterGain.gain.value = this.muted ? 0 : 0.42;
    this.masterGain.connect(this.ctx.destination);

    // Filtered noise buffer for wind & waterfall
    const len = this.ctx.sampleRate * 2;
    const buf = this.ctx.createBuffer(1, len, this.ctx.sampleRate);
    const data = buf.getChannelData(0);
    for (let i = 0; i < len; i++) {
      data[i] = Math.random() * 2 - 1;
    }

    const windSrc = this.ctx.createBufferSource();
    windSrc.buffer = buf;
    windSrc.loop = true;
    const windFilter = this.ctx.createBiquadFilter();
    windFilter.type = 'lowpass';
    windFilter.frequency.value = 340;
    this.windGain = this.ctx.createGain();
    this.windGain.gain.value = 0.05;
    windSrc.connect(windFilter).connect(this.windGain).connect(this.masterGain);
    windSrc.start();

    const wfSrc = this.ctx.createBufferSource();
    wfSrc.buffer = buf;
    wfSrc.loop = true;
    const wfFilter = this.ctx.createBiquadFilter();
    wfFilter.type = 'bandpass';
    wfFilter.frequency.value = 540;
    wfFilter.Q.value = 0.55;
    this.waterfallGain = this.ctx.createGain();
    this.waterfallGain.gain.value = 0.02;
    wfSrc.connect(wfFilter).connect(this.waterfallGain).connect(this.masterGain);
    wfSrc.start();

    this.initialized = true;
  }

  update(dt: number, cameraPos: THREE.Vector3, natureHealth: number, vegasIndex: number): void {
    if (!this.initialized || !this.ctx || !this.waterfallGain || !this.windGain || this.muted) return;

    const distWf = cameraPos.distanceTo(WATERFALL_POS);
    const wfLevel = Math.max(0.008, Math.min(0.24, 9.5 / Math.max(12, distWf)));
    this.waterfallGain.gain.setTargetAtTime(wfLevel, this.ctx.currentTime, 0.15);

    const elevWind = Math.max(0.03, Math.min(0.11, cameraPos.y * 0.0016));
    this.windGain.gain.setTargetAtTime(elevWind, this.ctx.currentTime, 0.2);

    // Birdsong chirps when nature is thriving
    this.birdCooldown -= dt;
    if (this.birdCooldown <= 0) {
      this.birdCooldown = 2.6 + Math.random() * 4.2 + (vegasIndex / 100) * 5;
      if (natureHealth > 40 && Math.random() < 0.72) {
        this.playBirdChirp();
      }
    }
  }

  private playBirdChirp(): void {
    if (!this.ctx || !this.masterGain) return;
    const t = this.ctx.currentTime;
    const osc = this.ctx.createOscillator();
    const g = this.ctx.createGain();
    const base = 1850 + Math.random() * 1100;
    osc.type = 'sine';
    osc.frequency.setValueAtTime(base, t);
    osc.frequency.exponentialRampToValueAtTime(base * 1.35, t + 0.07);
    osc.frequency.exponentialRampToValueAtTime(base * 0.92, t + 0.14);

    g.gain.setValueAtTime(0.0001, t);
    g.gain.linearRampToValueAtTime(0.045, t + 0.02);
    g.gain.exponentialRampToValueAtTime(0.0001, t + 0.16);
    osc.connect(g).connect(this.masterGain);
    osc.start(t);
    osc.stop(t + 0.17);
  }

  playFootstep(): void {
    if (!this.ctx || !this.masterGain || this.muted) return;
    const t = this.ctx.currentTime;
    const osc = this.ctx.createOscillator();
    const g = this.ctx.createGain();
    osc.type = 'triangle';
    osc.frequency.setValueAtTime(110 + Math.random() * 25, t);
    osc.frequency.exponentialRampToValueAtTime(48, t + 0.07);
    g.gain.setValueAtTime(0.06, t);
    g.gain.exponentialRampToValueAtTime(0.0001, t + 0.08);
    osc.connect(g).connect(this.masterGain);
    osc.start(t);
    osc.stop(t + 0.09);
  }

  playDiscovery(): void {
    if (!this.ctx || !this.masterGain || this.muted) return;
    const notes = [523.25, 659.25, 783.99, 1046.5];
    notes.forEach((freq, idx) => {
      const t = this.ctx!.currentTime + idx * 0.08;
      const osc = this.ctx!.createOscillator();
      const g = this.ctx!.createGain();
      osc.type = 'triangle';
      osc.frequency.setValueAtTime(freq, t);
      g.gain.setValueAtTime(0.001, t);
      g.gain.linearRampToValueAtTime(0.11, t + 0.02);
      g.gain.exponentialRampToValueAtTime(0.0001, t + 0.42);
      osc.connect(g).connect(this.masterGain!);
      osc.start(t);
      osc.stop(t + 0.44);
    });
  }

  playBuildEco(): void {
    if (!this.ctx || !this.masterGain || this.muted) return;
    const t = this.ctx.currentTime;
    const osc = this.ctx.createOscillator();
    const g = this.ctx.createGain();
    osc.type = 'sine';
    osc.frequency.setValueAtTime(220, t);
    osc.frequency.exponentialRampToValueAtTime(330, t + 0.11);
    g.gain.setValueAtTime(0.12, t);
    g.gain.exponentialRampToValueAtTime(0.0001, t + 0.16);
    osc.connect(g).connect(this.masterGain);
    osc.start(t);
    osc.stop(t + 0.17);
  }

  playBuildVegas(): void {
    if (!this.ctx || !this.masterGain || this.muted) return;
    [660, 880, 1320].forEach((freq, i) => {
      const t = this.ctx!.currentTime + i * 0.045;
      const osc = this.ctx!.createOscillator();
      const g = this.ctx!.createGain();
      osc.type = 'square';
      osc.frequency.setValueAtTime(freq, t);
      g.gain.setValueAtTime(0.045, t);
      g.gain.exponentialRampToValueAtTime(0.0001, t + 0.15);
      osc.connect(g).connect(this.masterGain!);
      osc.start(t);
      osc.stop(t + 0.16);
    });
  }

  playDemolish(): void {
    if (!this.ctx || !this.masterGain || this.muted) return;
    const t = this.ctx.currentTime;
    const osc = this.ctx.createOscillator();
    const g = this.ctx.createGain();
    osc.type = 'sawtooth';
    osc.frequency.setValueAtTime(190, t);
    osc.frequency.exponentialRampToValueAtTime(65, t + 0.18);
    g.gain.setValueAtTime(0.08, t);
    g.gain.exponentialRampToValueAtTime(0.0001, t + 0.2);
    osc.connect(g).connect(this.masterGain);
    osc.start(t);
    osc.stop(t + 0.21);
  }
}
