import * as THREE from 'three';

export class AtmosphereSystem {
  readonly group = new THREE.Group();
  readonly sunLight: THREE.DirectionalLight;
  readonly hemiLight: THREE.HemisphereLight;
  readonly ambientLight: THREE.AmbientLight;

  private readonly skyMesh: THREE.Mesh;
  private readonly skyMat: THREE.ShaderMaterial;
  private readonly sunDisc: THREE.Mesh;
  private readonly stars: THREE.Points;

  private timeOfDay = 9.5; // crisp alpine morning
  autoCycle = false;

  constructor(private readonly scene: THREE.Scene) {
    // Physically inspired Rayleigh/Mie Sky Dome + Animated Volumetric-Style FBM Clouds
    this.skyMat = new THREE.ShaderMaterial({
      side: THREE.BackSide,
      depthWrite: false,
      uniforms: {
        topColor: { value: new THREE.Color('#1d4ed8') },
        horizonColor: { value: new THREE.Color('#bae6fd') },
        bottomColor: { value: new THREE.Color('#dbeafe') },
        sunDir: { value: new THREE.Vector3(0.4, 0.5, -0.7).normalize() },
        sunColor: { value: new THREE.Color('#fff1c7') },
        cloudLitColor: { value: new THREE.Color('#ffffff') },
        cloudShadowColor: { value: new THREE.Color('#8ba3c4') },
        cloudDensity: { value: 0.65 },
        uTime: { value: 0 }
      },
      vertexShader: `
        varying vec3 vWorldPos;
        void main() {
          vec4 wp = modelMatrix * vec4(position, 1.0);
          vWorldPos = wp.xyz;
          gl_Position = projectionMatrix * viewMatrix * wp;
        }
      `,
      fragmentShader: `
        uniform vec3 topColor;
        uniform vec3 horizonColor;
        uniform vec3 bottomColor;
        uniform vec3 sunDir;
        uniform vec3 sunColor;
        uniform vec3 cloudLitColor;
        uniform vec3 cloudShadowColor;
        uniform float cloudDensity;
        uniform float uTime;
        varying vec3 vWorldPos;

        float hash21(vec2 p) {
          p = fract(p * vec2(123.34, 456.21));
          p += dot(p, p + 45.32);
          return fract(p.x * p.y);
        }

        float noise2(vec2 p) {
          vec2 i = floor(p);
          vec2 f = fract(p);
          vec2 u = f * f * (3.0 - 2.0 * f);
          float a = hash21(i);
          float b = hash21(i + vec2(1.0, 0.0));
          float c = hash21(i + vec2(0.0, 1.0));
          float d = hash21(i + vec2(1.0, 1.0));
          return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
        }

        float fbmCloud(vec2 p) {
          float v = 0.0;
          float a = 0.5;
          mat2 rot = mat2(0.8, -0.6, 0.6, 0.8);
          for (int i = 0; i < 5; i++) {
            v += a * noise2(p);
            p = rot * p * 2.05 + vec2(13.1, 7.7);
            a *= 0.5;
          }
          return v;
        }

        void main() {
          vec3 dir = normalize(vWorldPos);
          float h = dir.y;

          // Sky atmospheric gradient
          vec3 col = mix(horizonColor, topColor, pow(max(h, 0.0), 0.58));
          if (h < 0.0) {
            col = mix(horizonColor, bottomColor, min(1.0, -h * 4.5));
          }

          // Mie solar scatter halo
          float sunAmt = max(dot(dir, normalize(sunDir)), 0.0);
          col += sunColor * (pow(sunAmt, 12.0) * 0.24 + pow(sunAmt, 96.0) * 0.45) * smoothstep(-0.08, 0.25, sunDir.y);

          // Planar sky-dome projection for crisp soft alpine clouds
          if (h > 0.015) {
            vec2 skyUV = dir.xz / (h + 0.14);
            vec2 wind = vec2(uTime * 0.012, uTime * 0.004);
            float n1 = fbmCloud(skyUV * 1.15 + wind);
            float n2 = fbmCloud(skyUV * 2.4 - wind * 0.7 + vec2(4.2, 9.1));
            float raw = n1 * 0.72 + n2 * 0.28;
            float coverage = smoothstep(0.41, 0.72, raw * (0.7 + cloudDensity * 0.5));

            // Self-shadow offset toward sun
            vec2 sunStep = normalize(sunDir.xz + vec2(0.001, 0.001)) * 0.12;
            float nShadow = fbmCloud((skyUV + sunStep) * 1.15 + wind);
            float shade = smoothstep(0.32, 0.75, nShadow);
            vec3 cCol = mix(cloudLitColor, cloudShadowColor, shade * 0.78);
            cCol += sunColor * pow(sunAmt, 6.0) * 0.32 * (1.0 - shade);

            float horizonFade = smoothstep(0.015, 0.14, h);
            col = mix(col, cCol, coverage * horizonFade * 0.9);
          }

          gl_FragColor = vec4(col, 1.0);
        }
      `
    });
    this.skyMesh = new THREE.Mesh(new THREE.SphereGeometry(680, 48, 32), this.skyMat);
    this.group.add(this.skyMesh);

    // Sun Disc
    this.sunDisc = new THREE.Mesh(
      new THREE.SphereGeometry(14, 24, 24),
      new THREE.MeshBasicMaterial({ color: '#fff7d6' })
    );
    this.group.add(this.sunDisc);

    // Starfield
    const starCount = 650;
    const starPos = new Float32Array(starCount * 3);
    for (let i = 0; i < starCount; i++) {
      const theta = Math.random() * Math.PI * 2;
      const phi = Math.random() * Math.PI * 0.46;
      const r = 610;
      starPos[i * 3] = r * Math.sin(phi) * Math.cos(theta);
      starPos[i * 3 + 1] = r * Math.cos(phi) + 12;
      starPos[i * 3 + 2] = r * Math.sin(phi) * Math.sin(theta);
    }
    const starGeo = new THREE.BufferGeometry();
    starGeo.setAttribute('position', new THREE.BufferAttribute(starPos, 3));
    const starMat = new THREE.PointsMaterial({
      color: '#ffffff',
      size: 2.2,
      transparent: true,
      opacity: 0,
      depthWrite: false
    });
    this.stars = new THREE.Points(starGeo, starMat);
    this.group.add(this.stars);

    // Lighting
    this.ambientLight = new THREE.AmbientLight('#dbeafe', 0.42);
    this.hemiLight = new THREE.HemisphereLight('#bae6fd', '#365314', 0.65);

    this.sunLight = new THREE.DirectionalLight('#fff4db', 1.9);
    this.sunLight.castShadow = true;
    this.sunLight.shadow.mapSize.set(2048, 2048);
    this.sunLight.shadow.camera.near = 10;
    this.sunLight.shadow.camera.far = 480;
    this.sunLight.shadow.camera.left = -165;
    this.sunLight.shadow.camera.right = 165;
    this.sunLight.shadow.camera.top = 165;
    this.sunLight.shadow.camera.bottom = -165;
    this.sunLight.shadow.bias = -0.0002;
    this.sunLight.shadow.normalBias = 0.045;

    this.group.add(this.ambientLight, this.hemiLight, this.sunLight);
    this.scene.fog = new THREE.FogExp2('#c7e4f8', 0.00145);

    this.applyLighting(0);
  }

  getTimeOfDay(): number {
    return this.timeOfDay;
  }

  setTimeOfDay(hour: number): void {
    this.timeOfDay = ((hour % 24) + 24) % 24;
  }

  isNight(): boolean {
    return this.timeOfDay < 5.6 || this.timeOfDay > 19.6;
  }

  update(dt: number, vegasIndex: number): void {
    if (this.autoCycle) {
      this.timeOfDay = (this.timeOfDay + dt * 0.28) % 24;
    }
    this.skyMat.uniforms.uTime.value += dt;
    this.applyLighting(vegasIndex);
  }

  private applyLighting(vegasIndex: number): void {
    const sunAngle = ((this.timeOfDay - 6) / 24) * Math.PI * 2;
    const sunY = Math.sin(sunAngle) * 230;
    const sunX = Math.cos(sunAngle) * 170;
    const sunZ = -85;

    const daylight = Math.max(0, Math.min(1, (sunY + 22) / 70));
    const golden = Math.max(0, 1 - Math.abs(sunY - 30) / 48) * (sunY > -15 ? 1 : 0);
    const vegasFactor = Math.max(0, Math.min(1, vegasIndex / 100));

    const sunVec = new THREE.Vector3(sunX, sunY, sunZ).normalize();
    this.skyMat.uniforms.sunDir.value.copy(sunVec);

    if (sunY > -10) {
      this.sunLight.position.set(sunX, Math.max(46, sunY), sunZ);
      this.sunLight.intensity = 0.55 + daylight * 1.55;
      this.sunLight.color.set('#fff6de').lerp(new THREE.Color('#ff9d5c'), golden * 0.78);
      this.sunDisc.visible = true;
      this.sunDisc.position.set(sunX * 2.5, sunY * 2.5, sunZ * 2.5);
    } else {
      this.sunLight.position.set(-60, 120, 70);
      this.sunLight.intensity = 0.34 + vegasFactor * 0.14;
      this.sunLight.color.set('#93c5fd').lerp(new THREE.Color('#e879f9'), vegasFactor * 0.4);
      this.sunDisc.visible = false;
    }

    this.hemiLight.intensity = 0.28 + daylight * 0.58;
    this.ambientLight.intensity = 0.24 + daylight * 0.3 + vegasFactor * 0.14;

    const dayTop = new THREE.Color('#1d4ed8').lerp(new THREE.Color('#64748b'), vegasFactor * 0.35);
    const dayHoriz = new THREE.Color('#bae6fd').lerp(new THREE.Color('#d8b4fe'), vegasFactor * 0.25);

    const nightTop = new THREE.Color('#090d1f').lerp(new THREE.Color('#3b0764'), vegasFactor * 0.75);
    const nightHoriz = new THREE.Color('#1e293b').lerp(new THREE.Color('#9d174d'), vegasFactor * 0.8);

    const sunsetHoriz = new THREE.Color('#fb923c');

    const topCol = nightTop.clone().lerp(dayTop, daylight);
    const horizCol = nightHoriz.clone().lerp(dayHoriz, daylight).lerp(sunsetHoriz, golden * 0.65);

    this.skyMat.uniforms.topColor.value.copy(topCol);
    this.skyMat.uniforms.horizonColor.value.copy(horizCol);
    this.skyMat.uniforms.bottomColor.value.copy(horizCol).multiplyScalar(0.8);
    this.skyMat.uniforms.sunColor.value
      .set('#fff1c7')
      .lerp(new THREE.Color('#fb923c'), golden * 0.8);

    const cloudLit = new THREE.Color('#1e293b')
      .lerp(new THREE.Color('#f8fafc'), daylight)
      .lerp(new THREE.Color('#fed7aa'), golden * 0.75)
      .lerp(new THREE.Color('#f0abfc'), (1 - daylight) * vegasFactor * 0.65);
    const cloudShadow = new THREE.Color('#0f172a')
      .lerp(new THREE.Color('#8ea5c4'), daylight)
      .lerp(new THREE.Color('#9a3412'), golden * 0.45)
      .lerp(new THREE.Color('#701a75'), (1 - daylight) * vegasFactor * 0.7);

    this.skyMat.uniforms.cloudLitColor.value.copy(cloudLit);
    this.skyMat.uniforms.cloudShadowColor.value.copy(cloudShadow);

    if (this.scene.fog instanceof THREE.FogExp2) {
      this.scene.fog.color.copy(horizCol);
      this.scene.fog.density = 0.00142 + vegasFactor * 0.0011;
    }

    const starMat = this.stars.material as THREE.PointsMaterial;
    const nightFactor = Math.max(0, 1 - daylight * 1.4);
    starMat.opacity = nightFactor * (1 - vegasFactor * 0.85) * 0.92;
  }
}
