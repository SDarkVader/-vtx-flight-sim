import * as THREE from 'three';
import { OrbitControls } from 'three/addons/OrbitControls.js';
import { GLTFLoader } from 'three/addons/GLTFLoader.js';
import { EffectComposer } from 'three/addons/postprocessing/EffectComposer.js';
import { RenderPass } from 'three/addons/postprocessing/RenderPass.js';
import { UnrealBloomPass } from 'three/addons/postprocessing/UnrealBloomPass.js';
import { OutputPass } from 'three/addons/postprocessing/OutputPass.js';

/**
 * VTX JS - Nevaldi R0.1 Interactive Three.js WebGL Inspection Studio
 * Tuned for the owner-directed Petrol-Teal Carbon + Brushed Slate-Teal Titanium +
 * Electric-Teal (#00E5CC) & Burnt-Orange (#FF5A14) dual-tone emissive aesthetic.
 *
 * Coordinate convention:
 *   VTX / MuJoCo Z-up: +X forward, +Y left (port), +Z up, road plane Z = 0.
 *   glTF 2.0 Y-up:     +X forward, +Y up, -Z left (port) / +Z right (starboard), road plane Y = 0.
 *   Transform:         (x, y, z)_VTX -> (x, z, -y)_glTF.
 */

const MODEL_CATALOG = {
  nv001_visual: {
    key: 'nv001_visual',
    label: 'NV-001 Hero Visual GLB',
    profileId: 'nv001',
    url: '/public/assets/nevaldi-nv001-visual.glb',
    steerLimitDeg: 28,
    hoverNominalM: 0.35,
    liftStationsVtx: [
      [0.98, 0.25, 0.25],
      [0.98, -0.25, 0.25],
      [-1.0, 0.25, 0.25],
      [-1.0, -0.25, 0.25],
    ],
  },
  nv001_physics: {
    key: 'nv001_physics',
    label: 'NV-001 Physics Overlay GLB',
    profileId: 'nv001',
    url: '/assets/derived/nevaldi/nevaldi-nv001-inspection-physics.glb',
    steerLimitDeg: 28,
    hoverNominalM: 0.35,
    liftStationsVtx: [
      [0.98, 0.25, 0.25],
      [0.98, -0.25, 0.25],
      [-1.0, 0.25, 0.25],
      [-1.0, -0.25, 0.25],
    ],
  },
  drawing_r01_visual: {
    key: 'drawing_r01_visual',
    label: 'Drawing R0.1 Visual GLB',
    profileId: 'drawing_r01',
    url: '/assets/derived/nevaldi/nevaldi-drawing-r01-visual.glb',
    steerLimitDeg: 24,
    hoverNominalM: 0.30,
    liftStationsVtx: [
      [0.58, 0.28, 0.48],
      [0.58, -0.28, 0.48],
      [-0.62, 0.28, 0.48],
      [-0.62, -0.28, 0.48],
    ],
  },
};

const CAMERA_PRESETS = {
  hero: {
    label: 'HERO 3/4',
    pos: [3.15, 1.32, -3.15],
    target: [0.05, 0.48, 0.0],
  },
  left: {
    label: 'LEFT PROFILE (+Y PORT)',
    pos: [0.0, 0.62, -4.55],
    target: [0.0, 0.48, 0.0],
  },
  right: {
    label: 'RIGHT PROFILE (-Y STBD)',
    pos: [0.0, 0.62, 4.55],
    target: [0.0, 0.48, 0.0],
  },
  rear: {
    label: 'REAR 3/4',
    pos: [-3.15, 1.35, -3.05],
    target: [-0.08, 0.50, 0.0],
  },
  top: {
    label: 'TOP PLAN',
    pos: [0.0, 5.15, -0.02],
    target: [0.0, 0.45, 0.0],
  },
  front: {
    label: 'FRONT ORTHO-LIKE',
    pos: [4.25, 0.70, 0.0],
    target: [0.0, 0.52, 0.0],
  },
  underbody: {
    label: 'UNDERBODY LIFT DUCTS',
    pos: [1.35, -1.35, -2.25],
    target: [0.0, 0.34, 0.0],
  },
  cockpit: {
    label: 'COCKPIT CLOSE-UP',
    pos: [-0.95, 1.46, -1.25],
    target: [0.22, 0.72, 0.0],
  },
};

const KINEMATIC_NODE_NAMES = [
  'chassis',
  'front_steer',
  'front_fork_lower',
  'front_wheel',
  'rear_swingarm',
  'rear_wheel',
];

const RAKE_RAD = THREE.MathUtils.degToRad(22.0);
const DEFAULT_AXES_VTX = {
  front_steer: [-Math.sin(RAKE_RAD), 0, Math.cos(RAKE_RAD)],
  front_fork_lower: [-Math.sin(RAKE_RAD), 0, Math.cos(RAKE_RAD)],
  rear_swingarm: [0, 0, 1],
  front_wheel: [0, 1, 0],
  rear_wheel: [0, 1, 0],
};

function vtxAxisToGltf(axisVtx) {
  const v = new THREE.Vector3(axisVtx[0], axisVtx[2], -axisVtx[1]);
  if (v.lengthSq() < 1e-8) return new THREE.Vector3(0, 1, 0);
  return v.normalize();
}

function vtxPosToGltf(posVtx) {
  return new THREE.Vector3(posVtx[0], posVtx[2], -posVtx[1]);
}

function createStudioEnvironment(renderer, brightMode) {
  const pmrem = new THREE.PMREMGenerator(renderer);
  pmrem.compileEquirectangularShader();

  const envScene = new THREE.Scene();
  envScene.background = new THREE.Color(brightMode ? 0xd9e6ea : 0x040b0f);

  const addPanel = (color, intensity, pos, rot, scale) => {
    const geom = new THREE.PlaneGeometry(1, 1);
    const mat = new THREE.MeshBasicMaterial({
      color: new THREE.Color(color).multiplyScalar(intensity),
      side: THREE.DoubleSide,
    });
    const mesh = new THREE.Mesh(geom, mat);
    mesh.position.set(...pos);
    mesh.rotation.set(...rot);
    mesh.scale.set(...scale);
    envScene.add(mesh);
  };

  if (brightMode) {
    addPanel(0xffffff, 2.5, [0, 8, 0], [Math.PI / 2, 0, 0], [14, 8, 1]);
    addPanel(0xe6f6f7, 1.8, [7, 4, -5], [0, -Math.PI / 4, 0], [10, 5, 1]);
    addPanel(0xfff4eb, 1.6, [-7, 4, 5], [0, (3 * Math.PI) / 4, 0], [10, 5, 1]);
    addPanel(0xd4ebee, 1.15, [0, 2, 8], [0, Math.PI, 0], [12, 4, 1]);
    addPanel(0xd4ebee, 1.15, [0, 2, -8], [0, 0, 0], [12, 4, 1]);
  } else {
    // Automotive dark petrol-teal showroom: crisp overhead softbox strips,
    // cool electric-teal flank highlights, and warm burnt-orange low horizon bounce
    addPanel(0xdbf6f8, 3.3, [0, 7.6, 0], [Math.PI / 2, 0, 0], [10.5, 2.3, 1]);
    addPanel(0x7be0e3, 2.1, [5.6, 4.2, -5.4], [0, -Math.PI / 4, 0], [7.2, 2.0, 1]);
    addPanel(0xff8e52, 1.6, [-6.0, 3.4, 5.4], [0, (3 * Math.PI) / 4, 0], [6.5, 1.6, 1]);
    addPanel(0x00e5cc, 2.4, [0, 1.15, -7.6], [0, 0, 0], [8.5, 0.55, 1]);
    addPanel(0xff5a14, 1.9, [0, 0.95, 7.6], [0, Math.PI, 0], [7.0, 0.45, 1]);
  }

  const envRT = pmrem.fromScene(envScene, 0.04);
  pmrem.dispose();
  return envRT;
}

function createRadialGlowTexture(innerRgba, midRgba, outerRgba) {
  const size = 256;
  const canvas = document.createElement('canvas');
  canvas.width = size;
  canvas.height = size;
  const ctx = canvas.getContext('2d');
  const grad = ctx.createRadialGradient(size / 2, size / 2, 3, size / 2, size / 2, size / 2);
  grad.addColorStop(0.0, innerRgba);
  grad.addColorStop(0.34, midRgba);
  grad.addColorStop(0.72, outerRgba);
  grad.addColorStop(1.0, 'rgba(0, 0, 0, 0.0)');
  ctx.fillStyle = grad;
  ctx.fillRect(0, 0, size, size);
  const tex = new THREE.CanvasTexture(canvas);
  tex.colorSpace = THREE.SRGBColorSpace;
  return tex;
}

class NevaldiInspectionStudio {
  constructor() {
    this.canvas = document.getElementById('webgl-canvas');
    this.activeModelKey = 'nv001_visual';
    this.activeCameraKey = 'hero';
    this.theme = 'dark';
    this.ready = false;
    this.loadError = null;
    this.loadSeq = 0;
    this._bloomFailed = false;

    this.articulation = {
      steerDeg: 0.0,
      suspF: 0.0,
      suspR: 0.0,
      hoverM: 0.0,
      wheelSpin: 0.0,
      wheelAngleRad: 0.0,
    };

    this.visualOptions = {
      wireframe: false,
      grid: true,
      bloom: true,
      turntable: false,
      theme: 'dark',
    };

    this.loadedRoot = null;
    this.mixer = null;
    this.animClips = [];
    this.activeClipName = '';
    this.activeAction = null;
    this.animPlaying = false;
    this.nodeRig = {};
    this.boundNodes = {};
    this.emissiveMaterials = [];
    this.modelStats = null;
    this.physicsRegister = null;
    this.assetManifest = null;
    this.envRenderTarget = null;

    this._clock = new THREE.Clock();
    this._hoverPulseTime = 0;
    this._loader = new GLTFLoader();

    this._initThree();
    this._initSceneProps();
    this._bindUI();
    this._exposeAPI();

    this.applyTheme('dark');
    this.setCamera('hero', true);
    this._animate();

    this.reloadData();
    this.loadModel(this.activeModelKey);
  }

  _initThree() {
    this.renderer = new THREE.WebGLRenderer({
      canvas: this.canvas,
      antialias: true,
      alpha: false,
      powerPreference: 'high-performance',
      preserveDrawingBuffer: true,
    });
    this.renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
    this.renderer.toneMapping = THREE.ACESFilmicToneMapping;
    this.renderer.toneMappingExposure = 1.14;
    this.renderer.outputColorSpace = THREE.SRGBColorSpace;
    this.renderer.shadowMap.enabled = true;
    this.renderer.shadowMap.type = THREE.PCFSoftShadowMap;

    this.scene = new THREE.Scene();
    this.scene.background = new THREE.Color(0x040b0f);
    this.scene.fog = new THREE.FogExp2(0x040b0f, 0.022);

    this.camera = new THREE.PerspectiveCamera(38, 16 / 9, 0.05, 120);
    this.controls = new OrbitControls(this.camera, this.canvas);
    this.controls.enableDamping = true;
    this.controls.dampingFactor = 0.08;
    this.controls.minDistance = 0.65;
    this.controls.maxDistance = 24.0;
    this.controls.maxPolarAngle = Math.PI * 0.96;
    this._dirty = true;
    this._controlsActive = false;
    this.controls.addEventListener('start', () => {
      this._controlsActive = true;
      this._dirty = true;
    });
    this.controls.addEventListener('change', () => {
      this._dirty = true;
    });
    this.controls.addEventListener('end', () => {
      this._controlsActive = false;
      this._dirty = true;
    });

    // Post-processing bloom pipeline (showcases electric-teal & burnt-orange HDR emissives)
    this.composer = new EffectComposer(this.renderer);
    this.renderPass = new RenderPass(this.scene, this.camera);
    this.bloomPass = new UnrealBloomPass(
      new THREE.Vector2(window.innerWidth, window.innerHeight),
      0.46,
      0.56,
      0.78
    );
    this.outputPass = new OutputPass();
    this.composer.addPass(this.renderPass);
    this.composer.addPass(this.bloomPass);
    this.composer.addPass(this.outputPass);

    // Studio lighting rig: cool-neutral key + petrol-teal hemi + dual electric-teal / burnt-orange rims
    this.hemiLight = new THREE.HemisphereLight(0x88d4dc, 0x07171f, 0.72);
    this.scene.add(this.hemiLight);

    this.keyLight = new THREE.DirectionalLight(0xf0fbff, 2.45);
    this.keyLight.position.set(5.5, 8.6, -5.0);
    this.keyLight.castShadow = true;
    this.keyLight.shadow.mapSize.set(2048, 2048);
    this.keyLight.shadow.camera.near = 1.0;
    this.keyLight.shadow.camera.far = 25.0;
    const d = 3.2;
    this.keyLight.shadow.camera.left = -d;
    this.keyLight.shadow.camera.right = d;
    this.keyLight.shadow.camera.top = d;
    this.keyLight.shadow.camera.bottom = -d;
    this.keyLight.shadow.bias = -0.0005;
    this.scene.add(this.keyLight);

    this.fillLight = new THREE.DirectionalLight(0x6ecad4, 1.05);
    this.fillLight.position.set(-5.5, 4.2, 5.5);
    this.scene.add(this.fillLight);

    this.rimTealLight = new THREE.PointLight(0x00e5cc, 2.9, 13.0, 1.5);
    this.rimTealLight.position.set(2.2, 1.35, -2.7);
    this.scene.add(this.rimTealLight);

    this.rimOrangeLight = new THREE.PointLight(0xff5a14, 2.4, 11.0, 1.6);
    this.rimOrangeLight.position.set(-2.5, 1.15, 2.4);
    this.scene.add(this.rimOrangeLight);

    // Dynamic hover underbody bounce lights (burnt-orange core + electric-teal halo)
    this.underbodyOrangeLight = new THREE.PointLight(0xff5a14, 0.0, 4.8, 1.7);
    this.underbodyOrangeLight.position.set(0.0, 0.22, 0.0);
    this.scene.add(this.underbodyOrangeLight);

    this.underbodyTealLight = new THREE.PointLight(0x00e8d0, 0.0, 6.2, 1.6);
    this.underbodyTealLight.position.set(0.0, 0.28, 0.0);
    this.scene.add(this.underbodyTealLight);

    window.addEventListener('resize', () => this._handleResize());
    this._handleResize();
  }

  _initSceneProps() {
    // Deep petrol-teal reflective studio floor (FrontSide so underbody camera looks cleanly through from below)
    const floorGeom = new THREE.PlaneGeometry(40, 40);
    this.floorMat = new THREE.MeshStandardMaterial({
      color: 0x061116,
      roughness: 0.22,
      metalness: 0.62,
      side: THREE.FrontSide,
    });
    this.floorMesh = new THREE.Mesh(floorGeom, this.floorMat);
    this.floorMesh.rotation.x = -Math.PI / 2;
    this.floorMesh.position.y = -0.001;
    this.floorMesh.receiveShadow = true;
    this.scene.add(this.floorMesh);

    // Engineering metric grid & datum triad
    this.helpersGroup = new THREE.Group();
    this.helpersGroup.name = 'EngineeringHelpers';

    this.gridMajor = new THREE.GridHelper(12, 24, 0x0d7c86, 0x102731);
    this.gridMajor.position.y = 0.0005;
    this.helpersGroup.add(this.gridMajor);

    this.gridFine = new THREE.GridHelper(6, 60, 0x0a4952, 0x0b1d25);
    this.gridFine.position.y = 0.0003;
    this.gridFine.material.transparent = true;
    this.gridFine.material.opacity = 0.45;
    this.helpersGroup.add(this.gridFine);

    this.axesHelper = new THREE.AxesHelper(0.65);
    this.axesHelper.position.set(0, 0.003, 0);
    this.helpersGroup.add(this.axesHelper);

    // 3.40 m envelope reference frame on tarmac (burnt-orange subtle accent)
    const envPoints = [
      new THREE.Vector3(1.70, 0.002, -0.45),
      new THREE.Vector3(1.70, 0.002, 0.45),
      new THREE.Vector3(-1.70, 0.002, 0.45),
      new THREE.Vector3(-1.70, 0.002, -0.45),
      new THREE.Vector3(1.70, 0.002, -0.45),
    ];
    const envGeom = new THREE.BufferGeometry().setFromPoints(envPoints);
    this.envOutlineMat = new THREE.LineBasicMaterial({
      color: 0xff6a24,
      transparent: true,
      opacity: 0.36,
    });
    this.helpersGroup.add(new THREE.Line(envGeom, this.envOutlineMat));
    this.scene.add(this.helpersGroup);

    // Vehicle container (lifted during Hover Mode preview)
    this.vehicleAnchor = new THREE.Group();
    this.vehicleAnchor.name = 'VehicleAnchor';
    this.scene.add(this.vehicleAnchor);

    // Hover mode dual-tone plumes: burnt-orange plasma core + electric-teal outer halo
    this.hoverFxGroup = new THREE.Group();
    this.hoverFxGroup.visible = false;
    this.scene.add(this.hoverFxGroup);

    this.tealGlowTex = createRadialGlowTexture(
      'rgba(0, 240, 214, 0.92)',
      'rgba(0, 200, 190, 0.42)',
      'rgba(10, 110, 125, 0.14)'
    );
    this.orangeGlowTex = createRadialGlowTexture(
      'rgba(255, 130, 50, 0.98)',
      'rgba(255, 86, 18, 0.56)',
      'rgba(210, 55, 10, 0.12)'
    );

    this.hoverFloorTealMat = new THREE.MeshBasicMaterial({
      map: this.tealGlowTex,
      color: 0x00e8d0,
      transparent: true,
      opacity: 0.0,
      blending: THREE.AdditiveBlending,
      depthWrite: false,
      side: THREE.FrontSide,
    });
    this.hoverFloorTealPool = new THREE.Mesh(new THREE.PlaneGeometry(4.8, 2.3), this.hoverFloorTealMat);
    this.hoverFloorTealPool.rotation.x = -Math.PI / 2;
    this.hoverFloorTealPool.position.y = 0.004;
    this.hoverFxGroup.add(this.hoverFloorTealPool);

    this.thrusterOuterHalos = [];
    this.thrusterInnerCores = [];
    this.thrusterGroundTeal = [];
    this.thrusterGroundOrange = [];

    const outerConeGeom = new THREE.CylinderGeometry(0.14, 0.24, 1.0, 24, 1, true);
    outerConeGeom.translate(0, -0.5, 0);
    const innerConeGeom = new THREE.CylinderGeometry(0.085, 0.14, 1.0, 20, 1, true);
    innerConeGeom.translate(0, -0.5, 0);

    for (let i = 0; i < 4; i++) {
      const haloMat = new THREE.MeshBasicMaterial({
        color: 0x00e8d0,
        transparent: true,
        opacity: 0.22,
        blending: THREE.AdditiveBlending,
        depthWrite: false,
        side: THREE.DoubleSide,
      });
      const haloCone = new THREE.Mesh(outerConeGeom, haloMat);
      this.hoverFxGroup.add(haloCone);
      this.thrusterOuterHalos.push(haloCone);

      const coreMat = new THREE.MeshBasicMaterial({
        color: 0xff5a14,
        transparent: true,
        opacity: 0.34,
        blending: THREE.AdditiveBlending,
        depthWrite: false,
        side: THREE.DoubleSide,
      });
      const coreCone = new THREE.Mesh(innerConeGeom, coreMat);
      this.hoverFxGroup.add(coreCone);
      this.thrusterInnerCores.push(coreCone);

      const spotTealMat = new THREE.MeshBasicMaterial({
        map: this.tealGlowTex,
        color: 0x00eed8,
        transparent: true,
        opacity: 0.45,
        blending: THREE.AdditiveBlending,
        depthWrite: false,
      });
      const spotTeal = new THREE.Mesh(new THREE.PlaneGeometry(1.15, 1.15), spotTealMat);
      spotTeal.rotation.x = -Math.PI / 2;
      spotTeal.position.y = 0.0055;
      this.hoverFxGroup.add(spotTeal);
      this.thrusterGroundTeal.push(spotTeal);

      const spotOrangeMat = new THREE.MeshBasicMaterial({
        map: this.orangeGlowTex,
        color: 0xff6b22,
        transparent: true,
        opacity: 0.62,
        blending: THREE.AdditiveBlending,
        depthWrite: false,
      });
      const spotOrange = new THREE.Mesh(new THREE.PlaneGeometry(0.62, 0.62), spotOrangeMat);
      spotOrange.rotation.x = -Math.PI / 2;
      spotOrange.position.y = 0.0068;
      this.hoverFxGroup.add(spotOrange);
      this.thrusterGroundOrange.push(spotOrange);
    }
  }

  _handleResize() {
    const wrap = this.canvas.parentElement;
    if (!wrap) return;
    const width = Math.max(wrap.clientWidth, 1);
    const height = Math.max(wrap.clientHeight, 1);
    this.camera.aspect = width / height;
    this.camera.updateProjectionMatrix();
    this.renderer.setSize(width, height, false);
    this.composer.setSize(width, height);
    this.bloomPass.setSize(width, height);
  }

  applyTheme(theme) {
    const bright = theme === 'bright';
    this.theme = bright ? 'bright' : 'dark';
    this.visualOptions.theme = this.theme;
    document.documentElement.setAttribute('data-theme', this.theme);

    if (this.envRenderTarget) {
      this.envRenderTarget.dispose();
    }
    this.envRenderTarget = createStudioEnvironment(this.renderer, bright);
    this.scene.environment = this.envRenderTarget.texture;

    if (bright) {
      this.scene.background = new THREE.Color(0xd8e5e8);
      this.scene.fog = new THREE.FogExp2(0xd8e5e8, 0.015);
      this.floorMat.color.setHex(0xc4d6db);
      this.floorMat.roughness = 0.52;
      this.floorMat.metalness = 0.14;
      this.hemiLight.color.setHex(0xffffff);
      this.hemiLight.groundColor.setHex(0x7c97a0);
      this.hemiLight.intensity = 1.28;
      this.keyLight.intensity = 2.65;
      this.fillLight.intensity = 1.45;
      this.rimTealLight.intensity = 0.65;
      this.rimOrangeLight.intensity = 0.55;
      this.renderer.toneMappingExposure = 1.06;
      this.bloomPass.strength = 0.20;
      this.bloomPass.threshold = 0.94;
    } else {
      this.scene.background = new THREE.Color(0x040b0f);
      this.scene.fog = new THREE.FogExp2(0x040b0f, 0.022);
      this.floorMat.color.setHex(0x061116);
      this.floorMat.roughness = 0.22;
      this.floorMat.metalness = 0.62;
      this.hemiLight.color.setHex(0x88d4dc);
      this.hemiLight.groundColor.setHex(0x07171f);
      this.hemiLight.intensity = 0.74;
      this.keyLight.intensity = 2.45;
      this.fillLight.intensity = 1.05;
      this.rimTealLight.intensity = 2.9;
      this.rimOrangeLight.intensity = 2.4;
      this.renderer.toneMappingExposure = 1.15;
      this.bloomPass.strength = 0.46;
      this.bloomPass.threshold = 0.78;
    }

    document.querySelectorAll('[data-theme-set]').forEach((btn) => {
      btn.classList.toggle('active', btn.dataset.themeSet === this.theme);
    });
  }

  setCamera(presetKey, instant = true) {
    let key = 'hero';
    if (typeof presetKey === 'string') {
      const norm = presetKey.trim().toLowerCase();
      if (CAMERA_PRESETS[norm]) {
        key = norm;
      } else {
        const aliasMap = {
          'hero 3/4': 'hero',
          'left profile': 'left',
          'right profile': 'right',
          'rear 3/4': 'rear',
          'top plan': 'top',
          front: 'front',
          'underbody ducts': 'underbody',
          'cockpit close-up': 'cockpit',
          cockpit: 'cockpit',
        };
        if (aliasMap[norm]) key = aliasMap[norm];
      }
    }
    const preset = CAMERA_PRESETS[key];
    this.activeCameraKey = key;

    const hoverLift = this.articulation.hoverM;
    this.camera.position.set(preset.pos[0], preset.pos[1] + hoverLift * 0.5, preset.pos[2]);
    this.controls.target.set(preset.target[0], preset.target[1] + hoverLift * 0.6, preset.target[2]);
    if (instant) {
      const prevDamp = this.controls.enableDamping;
      this.controls.enableDamping = false;
      this.controls.update();
      this.controls.enableDamping = prevDamp;
    } else {
      this.controls.update();
    }

    document.querySelectorAll('.cam-btn').forEach((btn) => {
      btn.classList.toggle('active', btn.dataset.cam === key);
    });
    const labelEl = document.getElementById('hud-camera-label');
    if (labelEl) labelEl.textContent = `CAM: ${preset.label}`;
  }

  _disposeCurrentModel() {
    if (this.mixer) {
      this.mixer.stopAllAction();
      this.mixer = null;
    }
    this.animClips = [];
    this.activeClipName = '';
    this.activeAction = null;
    this.animPlaying = false;
    if (!this.loadedRoot) return;
    this.vehicleAnchor.remove(this.loadedRoot);
    this.loadedRoot.traverse((obj) => {
      if (obj.geometry) obj.geometry.dispose();
      if (obj.material) {
        const mats = Array.isArray(obj.material) ? obj.material : [obj.material];
        mats.forEach((m) => {
          for (const prop of ['map', 'normalMap', 'roughnessMap', 'metalnessMap', 'emissiveMap', 'aoMap']) {
            if (m[prop] && typeof m[prop].dispose === 'function') m[prop].dispose();
          }
          m.dispose();
        });
      }
    });
    this.loadedRoot = null;
    this.nodeRig = {};
    this.boundNodes = {};
    this.emissiveMaterials = [];
    this.modelStats = null;
  }

  _setupAnimations(clips) {
    this.animClips = Array.isArray(clips) ? [...clips].sort((a, b) => a.name.localeCompare(b.name)) : [];
    const sel = document.getElementById('anim-select');
    const tag = document.getElementById('anim-count-tag');
    const btnPlay = document.getElementById('btn-anim-play');
    const scrub = document.getElementById('slider-anim-scrub');
    const timeOut = document.getElementById('val-anim-time');
    if (tag) tag.textContent = `${this.animClips.length} clip${this.animClips.length === 1 ? '' : 's'}`;
    if (sel) {
      sel.innerHTML = '';
      if (this.animClips.length === 0) {
        const opt = document.createElement('option');
        opt.value = '';
        opt.textContent = 'No embedded clips';
        sel.appendChild(opt);
      } else {
        for (const c of this.animClips) {
          const opt = document.createElement('option');
          opt.value = c.name;
          opt.textContent = `${c.name} (${c.duration.toFixed(1)}s)`;
          sel.appendChild(opt);
        }
      }
    }
    if (this.loadedRoot && this.animClips.length > 0) {
      this.mixer = new THREE.AnimationMixer(this.loadedRoot);
      this.selectAnimation(this.animClips[0].name, false);
    } else {
      if (btnPlay) btnPlay.textContent = 'Play';
      if (scrub) scrub.value = '0';
      if (timeOut) timeOut.textContent = '0.00 / 0.00 s';
    }
  }

  selectAnimation(name, autoPlay = false) {
    if (!this.mixer) return;
    const clip = this.animClips.find((c) => c.name === name) || this.animClips[0];
    if (!clip) return;
    this.mixer.stopAllAction();
    this.activeClipName = clip.name;
    this.activeAction = this.mixer.clipAction(clip);
    this.activeAction.setLoop(THREE.LoopRepeat, Infinity);
    this.activeAction.reset();
    this.activeAction.play();
    this.activeAction.paused = !autoPlay;
    this.animPlaying = Boolean(autoPlay);
    this.mixer.setTime(0);
    const sel = document.getElementById('anim-select');
    if (sel) sel.value = clip.name;
    const btnPlay = document.getElementById('btn-anim-play');
    if (btnPlay) btnPlay.textContent = this.animPlaying ? 'Pause' : 'Play';
    this._syncAnimReadout();
    this._dirty = true;
  }

  setAnimationTime(seconds) {
    if (!this.mixer || !this.activeAction) return;
    const dur = Math.max(0.001, this.activeAction.getClip().duration);
    const clamped = THREE.MathUtils.clamp(Number(seconds) || 0, 0, dur);
    this.activeAction.paused = true;
    this.animPlaying = false;
    this.activeAction.time = clamped;
    this.mixer.update(0);
    const btnPlay = document.getElementById('btn-anim-play');
    if (btnPlay) btnPlay.textContent = 'Play';
    this._syncAnimReadout();
    this._dirty = true;
  }

  stopAnimation() {
    if (!this.mixer || !this.activeAction) return;
    this.animPlaying = false;
    this.activeAction.paused = true;
    this.activeAction.time = 0;
    this.mixer.update(0);
    const btnPlay = document.getElementById('btn-anim-play');
    if (btnPlay) btnPlay.textContent = 'Play';
    this._applyArticulationTransforms();
    this._syncAnimReadout();
    this._dirty = true;
  }

  _syncAnimReadout() {
    const scrub = document.getElementById('slider-anim-scrub');
    const timeOut = document.getElementById('val-anim-time');
    if (!this.activeAction) return;
    const dur = Math.max(0.001, this.activeAction.getClip().duration);
    const cur = this.activeAction.time % dur;
    if (scrub) scrub.value = String(cur / dur);
    if (timeOut) timeOut.textContent = `${cur.toFixed(2)} / ${dur.toFixed(2)} s`;
  }

  async loadModel(modelKey) {
    const entry = MODEL_CATALOG[modelKey] || MODEL_CATALOG.nv001_visual;
    this.activeModelKey = entry.key;
    this.ready = false;
    this.loadError = null;
    const seq = ++this.loadSeq;

    document.querySelectorAll('.model-tab').forEach((tab) => {
      const isActive = tab.dataset.model === entry.key;
      tab.classList.toggle('active', isActive);
      tab.setAttribute('aria-selected', String(isActive));
    });

    const hudModel = document.getElementById('hud-active-model');
    if (hudModel) hudModel.textContent = entry.label;
    const profileTag = document.getElementById('glb-profile-tag');
    if (profileTag) profileTag.textContent = entry.profileId;

    const steerSlider = document.getElementById('slider-steer');
    if (steerSlider) {
      steerSlider.min = String(-entry.steerLimitDeg);
      steerSlider.max = String(entry.steerLimitDeg);
      const clampedSteer = THREE.MathUtils.clamp(
        this.articulation.steerDeg,
        -entry.steerLimitDeg,
        entry.steerLimitDeg
      );
      this.articulation.steerDeg = clampedSteer;
      steerSlider.value = String(clampedSteer);
    }

    this._setLoadingState(true, `Loading ${entry.label}…`, entry.url);
    this._setStatusPill('loading', 'LOADING');
    this._showError(false);

    try {
      const gltf = await new Promise((resolve, reject) => {
        this._loader.load(
          `${entry.url}?t=${Date.now()}`,
          resolve,
          undefined,
          (err) => reject(err || new Error(`Failed to fetch ${entry.url}`))
        );
      });

      if (seq !== this.loadSeq) return this.getStatus();

      this._disposeCurrentModel();
      this.loadedRoot = gltf.scene;
      this.vehicleAnchor.add(this.loadedRoot);

      this._setupModelRigAndStats(this.loadedRoot);
      this._setupAnimations(gltf.animations);
      this._applyWireframe(this.visualOptions.wireframe);
      this._applyEmissiveBoost(this.visualOptions.bloom);
      this._applyArticulationTransforms();
      this._renderPhysicsPanel();

      this.ready = true;
      this._setLoadingState(false);
      this._setStatusPill('ready', 'READY');
      this._renderOnce();
      return this.getStatus();
    } catch (err) {
      if (seq !== this.loadSeq) return this.getStatus();
      this._disposeCurrentModel();
      this.loadError = err && err.message ? err.message : String(err);
      this.ready = false;
      this._setLoadingState(false);
      this._setStatusPill('error', 'AWAITING GLB');
      this._showError(
        true,
        `${entry.label} unavailable`,
        `Could not load ${entry.url} (${this.loadError}). Once the Blender asset pipeline generates this GLB, click Refresh.`
      );
      this._renderGlbStats();
      this._renderNodeBadges();
      this._renderPhysicsPanel();
      this._dirty = true;
      return this.getStatus();
    }
  }

  _setupModelRigAndStats(root) {
    let nodeCount = 0;
    let meshCount = 0;
    let triCount = 0;
    let vertCount = 0;
    const materials = new Set();
    const nodesByName = new Map();

    root.updateMatrixWorld(true);

    root.traverse((obj) => {
      nodeCount++;
      if (obj.name) {
        nodesByName.set(obj.name, obj);
      }
      if (obj.isMesh) {
        meshCount++;
        obj.castShadow = true;
        obj.receiveShadow = true;

        const geom = obj.geometry;
        if (geom) {
          const posAttr = geom.attributes.position;
          if (posAttr) vertCount += posAttr.count;
          if (geom.index) {
            triCount += Math.floor(geom.index.count / 3);
          } else if (posAttr) {
            triCount += Math.floor(posAttr.count / 3);
          }
        }

        const mats = Array.isArray(obj.material) ? obj.material : [obj.material];
        mats.forEach((m) => {
          if (!m) return;
          materials.add(m);
          if (m.emissive && (m.emissive.r > 0.01 || m.emissive.g > 0.01 || m.emissive.b > 0.01)) {
            if (m.userData._baseEmissiveIntensity === undefined) {
              m.userData._baseEmissiveIntensity = m.emissiveIntensity !== undefined ? m.emissiveIntensity : 1.0;
            }
            this.emissiveMaterials.push(m);
          }
        });
      }
    });

    this.nodeRig = {};
    this.boundNodes = {};
    for (const name of KINEMATIC_NODE_NAMES) {
      let node = nodesByName.get(name) || null;
      if (!node) {
        for (const [k, v] of nodesByName.entries()) {
          if (k === name || k.toLowerCase() === name || k.startsWith(`${name}.`)) {
            node = v;
            break;
          }
        }
      }
      this.boundNodes[name] = Boolean(node);
      if (node) {
        let axisVtx = DEFAULT_AXES_VTX[name] || null;
        if (node.userData && Array.isArray(node.userData.axis_parent) && node.userData.axis_parent.length === 3) {
          axisVtx = node.userData.axis_parent;
        }
        this.nodeRig[name] = {
          node,
          basePos: node.position.clone(),
          baseQuat: node.quaternion.clone(),
          axisGltf: axisVtx ? vtxAxisToGltf(axisVtx) : null,
        };
      }
    }

    const prevAnchorY = this.vehicleAnchor.position.y;
    this.vehicleAnchor.position.y = 0;
    root.updateMatrixWorld(true);
    const bbox = new THREE.Box3().setFromObject(root);
    this.vehicleAnchor.position.y = prevAnchorY;

    const size = new THREE.Vector3();
    bbox.getSize(size);

    this.modelStats = {
      nodes: nodeCount,
      meshes: meshCount,
      triangles: triCount,
      vertices: vertCount,
      materials: materials.size,
      bboxGltfMin: [bbox.min.x, bbox.min.y, bbox.min.z],
      bboxGltfMax: [bbox.max.x, bbox.max.y, bbox.max.z],
      sizeGltf: [size.x, size.y, size.z],
      sizeVtx: [size.x, size.z, size.y],
      tyreYMin: bbox.min.y,
    };

    this._renderGlbStats();
    this._renderNodeBadges();
  }

  _renderGlbStats() {
    const s = this.modelStats;
    const setText = (id, text) => {
      const el = document.getElementById(id);
      if (el) el.textContent = text;
    };
    if (!s) {
      ['stat-nodes', 'stat-meshes', 'stat-tris', 'stat-verts', 'stat-mats', 'stat-ymin'].forEach((id) =>
        setText(id, '—')
      );
      setText('stat-bbox-gltf', 'no GLB loaded');
      setText('stat-bbox-vtx', '—');
      return;
    }
    setText('stat-nodes', s.nodes.toLocaleString());
    setText('stat-meshes', s.meshes.toLocaleString());
    setText('stat-tris', s.triangles.toLocaleString());
    setText('stat-verts', s.vertices.toLocaleString());
    setText('stat-mats', s.materials.toLocaleString());
    setText('stat-ymin', `${(s.tyreYMin * 1000).toFixed(1)} mm`);

    const f = (n) => n.toFixed(3);
    setText(
      'stat-bbox-gltf',
      `X[${f(s.bboxGltfMin[0])}..${f(s.bboxGltfMax[0])}] Y[${f(s.bboxGltfMin[1])}..${f(s.bboxGltfMax[1])}] Z[${f(s.bboxGltfMin[2])}..${f(s.bboxGltfMax[2])}]`
    );
    setText(
      'stat-bbox-vtx',
      `L ${f(s.sizeVtx[0])} m × W ${f(s.sizeVtx[1])} m × H ${f(s.sizeVtx[2])} m`
    );
  }

  _renderNodeBadges() {
    const container = document.getElementById('node-badges');
    if (!container) return;
    container.innerHTML = '';
    for (const name of KINEMATIC_NODE_NAMES) {
      const ok = Boolean(this.boundNodes[name]);
      const span = document.createElement('span');
      span.className = `node-badge ${ok ? 'ok' : 'missing'}`;
      span.textContent = `${ok ? '✓' : '○'} ${name}`;
      container.appendChild(span);
    }
  }

  _applyArticulationTransforms() {
    const { steerDeg, suspF, suspR, hoverM, wheelAngleRad } = this.articulation;
    const tmpQuat = new THREE.Quaternion();

    this.vehicleAnchor.position.y = hoverM;

    if (this.nodeRig.front_steer && this.nodeRig.front_steer.axisGltf) {
      const rig = this.nodeRig.front_steer;
      tmpQuat.setFromAxisAngle(rig.axisGltf, THREE.MathUtils.degToRad(steerDeg));
      rig.node.quaternion.copy(rig.baseQuat).multiply(tmpQuat);
    }

    if (this.nodeRig.front_fork_lower && this.nodeRig.front_fork_lower.axisGltf) {
      const rig = this.nodeRig.front_fork_lower;
      rig.node.position.copy(rig.basePos).addScaledVector(rig.axisGltf, suspF);
    }

    if (this.nodeRig.rear_swingarm && this.nodeRig.rear_swingarm.axisGltf) {
      const rig = this.nodeRig.rear_swingarm;
      rig.node.position.copy(rig.basePos).addScaledVector(rig.axisGltf, suspR);
    }

    for (const wName of ['front_wheel', 'rear_wheel']) {
      if (this.nodeRig[wName] && this.nodeRig[wName].axisGltf) {
        const rig = this.nodeRig[wName];
        tmpQuat.setFromAxisAngle(rig.axisGltf, wheelAngleRad);
        rig.node.quaternion.copy(rig.baseQuat).multiply(tmpQuat);
      }
    }

    // Hover mode dual burnt-orange core + electric-teal halo underbody plumes
    const entry = MODEL_CATALOG[this.activeModelKey] || MODEL_CATALOG.nv001_visual;
    const hoverActive = hoverM > 0.005;
    this.hoverFxGroup.visible = hoverActive;
    if (hoverActive) {
      const intensityScale = THREE.MathUtils.clamp(hoverM / 0.35, 0.25, 1.35);
      const pulse = 0.88 + 0.12 * Math.sin(this._hoverPulseTime * 7.5);
      const corePulse = 0.85 + 0.15 * Math.cos(this._hoverPulseTime * 11.2);

      this.underbodyOrangeLight.intensity = 5.2 * intensityScale * corePulse;
      this.underbodyOrangeLight.position.y = Math.max(0.10, hoverM + 0.16);
      this.underbodyTealLight.intensity = 4.0 * intensityScale * pulse;
      this.underbodyTealLight.position.y = Math.max(0.14, hoverM + 0.22);

      this.hoverFloorTealMat.opacity = THREE.MathUtils.clamp(0.36 * intensityScale * pulse, 0.10, 0.56);

      entry.liftStationsVtx.forEach((stVtx, idx) => {
        const posGltf = vtxPosToGltf(stVtx);
        const topY = posGltf.y + hoverM;
        const height = Math.max(topY, 0.08);

        const halo = this.thrusterOuterHalos[idx];
        halo.position.set(posGltf.x, topY, posGltf.z);
        halo.scale.set(1.0, height, 1.0);
        halo.material.opacity = 0.20 * intensityScale * pulse;

        const core = this.thrusterInnerCores[idx];
        core.position.set(posGltf.x, topY, posGltf.z);
        core.scale.set(1.0, height * 0.96, 1.0);
        core.material.opacity = 0.36 * intensityScale * corePulse;

        const spotTeal = this.thrusterGroundTeal[idx];
        spotTeal.position.set(posGltf.x, 0.0055, posGltf.z);
        spotTeal.material.opacity = 0.44 * intensityScale * pulse;

        const spotOrange = this.thrusterGroundOrange[idx];
        spotOrange.position.set(posGltf.x, 0.0068, posGltf.z);
        spotOrange.material.opacity = 0.64 * intensityScale * corePulse;
      });
    } else {
      this.underbodyOrangeLight.intensity = 0.0;
      this.underbodyTealLight.intensity = 0.0;
    }

    const hudMode = document.getElementById('hud-mode-badge');
    if (hudMode) {
      hudMode.textContent = hoverActive
        ? `HOVER PREVIEW (+${hoverM.toFixed(2)} m)`
        : 'ROAD DATUM (0.00 m)';
      hudMode.classList.toggle('orange-active', hoverActive);
    }

    this._syncArticulationOutputs();
  }

  _syncArticulationOutputs() {
    const setOut = (id, txt) => {
      const el = document.getElementById(id);
      if (el) el.textContent = txt;
    };
    setOut('val-steer', `${this.articulation.steerDeg >= 0 ? '+' : ''}${this.articulation.steerDeg.toFixed(1)}°`);
    setOut('val-susp-f', `${this.articulation.suspF >= 0 ? '+' : ''}${(this.articulation.suspF * 1000).toFixed(1)} mm`);
    setOut('val-susp-r', `${this.articulation.suspR >= 0 ? '+' : ''}${(this.articulation.suspR * 1000).toFixed(1)} mm`);
    setOut('val-wheel-spin', `${this.articulation.wheelSpin.toFixed(1)} rad/s`);
    setOut('val-hover', `${this.articulation.hoverM.toFixed(2)} m`);

    document.querySelectorAll('.hover-presets .btn-chip').forEach((btn) => {
      const target = parseFloat(btn.dataset.hover);
      btn.classList.toggle('active', Math.abs(target - this.articulation.hoverM) < 0.008);
    });
  }

  setArticulation(patch = {}) {
    const entry = MODEL_CATALOG[this.activeModelKey] || MODEL_CATALOG.nv001_visual;
    if (patch.steerDeg !== undefined) {
      this.articulation.steerDeg = THREE.MathUtils.clamp(
        Number(patch.steerDeg),
        -entry.steerLimitDeg,
        entry.steerLimitDeg
      );
      const el = document.getElementById('slider-steer');
      if (el) el.value = String(this.articulation.steerDeg);
    }
    if (patch.suspF !== undefined) {
      this.articulation.suspF = THREE.MathUtils.clamp(Number(patch.suspF), -0.055, 0.095);
      const el = document.getElementById('slider-susp-f');
      if (el) el.value = String(this.articulation.suspF);
    }
    if (patch.suspR !== undefined) {
      this.articulation.suspR = THREE.MathUtils.clamp(Number(patch.suspR), -0.055, 0.095);
      const el = document.getElementById('slider-susp-r');
      if (el) el.value = String(this.articulation.suspR);
    }
    if (patch.hoverM !== undefined) {
      this.articulation.hoverM = THREE.MathUtils.clamp(Number(patch.hoverM), 0.0, 0.70);
      const el = document.getElementById('slider-hover');
      if (el) el.value = String(this.articulation.hoverM);
    }
    if (patch.wheelSpin !== undefined) {
      this.articulation.wheelSpin = THREE.MathUtils.clamp(Number(patch.wheelSpin), 0.0, 25.0);
      const el = document.getElementById('slider-wheel-spin');
      if (el) el.value = String(this.articulation.wheelSpin);
    }
    if (patch.wheelSpinDeg !== undefined || patch.wheelAngleDeg !== undefined) {
      const deg = patch.wheelSpinDeg !== undefined ? patch.wheelSpinDeg : patch.wheelAngleDeg;
      this.articulation.wheelAngleRad = THREE.MathUtils.degToRad(Number(deg));
    }

    this._applyArticulationTransforms();
    this._renderOnce();
  }

  _applyWireframe(enabled) {
    this.visualOptions.wireframe = Boolean(enabled);
    if (!this.loadedRoot) return;
    this.loadedRoot.traverse((obj) => {
      if (obj.isMesh && obj.material) {
        const mats = Array.isArray(obj.material) ? obj.material : [obj.material];
        mats.forEach((m) => {
          m.wireframe = this.visualOptions.wireframe;
        });
      }
    });
  }

  _applyEmissiveBoost(enabled) {
    this.visualOptions.bloom = Boolean(enabled);
    const scale = this.visualOptions.bloom ? 1.25 : 0.78;
    for (const m of this.emissiveMaterials) {
      const base = m.userData._baseEmissiveIntensity !== undefined ? m.userData._baseEmissiveIntensity : 1.0;
      m.emissiveIntensity = base * scale;
    }
  }

  setVisualOptions(opts = {}) {
    if (opts.wireframe !== undefined) {
      this._applyWireframe(opts.wireframe);
      const el = document.getElementById('toggle-wireframe');
      if (el) el.checked = this.visualOptions.wireframe;
    }
    if (opts.grid !== undefined) {
      this.visualOptions.grid = Boolean(opts.grid);
      this.helpersGroup.visible = this.visualOptions.grid;
      const el = document.getElementById('toggle-grid');
      if (el) el.checked = this.visualOptions.grid;
    }
    if (opts.bloom !== undefined) {
      this._applyEmissiveBoost(opts.bloom);
      const el = document.getElementById('toggle-bloom');
      if (el) el.checked = this.visualOptions.bloom;
    }
    if (opts.turntable !== undefined) {
      this.visualOptions.turntable = Boolean(opts.turntable);
      const el = document.getElementById('toggle-turntable');
      if (el) el.checked = this.visualOptions.turntable;
    }
    if (opts.theme !== undefined) {
      this.applyTheme(opts.theme);
    }
    this._renderOnce();
  }

  async reloadData() {
    const fetchJson = async (url) => {
      try {
        const res = await fetch(`${url}?t=${Date.now()}`);
        if (!res.ok) return null;
        return await res.json();
      } catch {
        return null;
      }
    };

    const [reg, manifest] = await Promise.all([
      fetchJson('/inputs/nevaldi/nevaldi_physics_register.json'),
      fetchJson('/assets/derived/nevaldi/asset_build_manifest.json'),
    ]);

    this.physicsRegister = reg;
    this.assetManifest = manifest;
    this._renderPhysicsPanel();
  }

  _extractProfileRecord(reg, profileId) {
    if (!reg || typeof reg !== 'object') return null;
    if (reg.configurations && reg.configurations[profileId]) return reg.configurations[profileId];
    if (reg.profiles && reg.profiles[profileId]) return reg.profiles[profileId];
    if (reg[profileId]) return reg[profileId];
    return reg;
  }

  _renderPhysicsPanel() {
    const tag = document.getElementById('physics-status-tag');
    const summaryEl = document.getElementById('physics-summary');
    const gatesEl = document.getElementById('gates-list');
    if (!tag || !summaryEl || !gatesEl) return;

    if (!this.physicsRegister) {
      tag.textContent = 'PENDING';
      tag.className = 'tag pending';
      summaryEl.innerHTML =
        '<p class="muted">Awaiting compiled <code>inputs/nevaldi/nevaldi_physics_register.json</code>. Refresh once physics verification completes.</p>';
      gatesEl.innerHTML = '';
      return;
    }

    const entry = MODEL_CATALOG[this.activeModelKey] || MODEL_CATALOG.nv001_visual;
    const cfg = this._extractProfileRecord(this.physicsRegister, entry.profileId) || {};
    const occ = cfg.occupied || cfg;
    const ver = this.physicsRegister.corrected_verification?.[entry.profileId] || {};

    const solver = occ.solver || {};
    const comp = occ.composite_mass_properties || {};
    const inertiaObj = comp.inertia_about_cg_chassis_kgm2 || {};
    const analytic = occ.analytic_calculations || {};
    const mt = analytic.lift_disk_momentum_theory || {};
    const parity = ver.visual_vs_physics_parity || {};

    const simHz = solver.sim_rate_hz ?? 400;
    const integrator = solver.integrator ?? 'implicitfast';
    const mass = comp.total_mass_kg ?? null;
    const cg = comp.derived_cg_chassis_m ?? null;
    const leanDeg = comp.static_analytic_lean_clearance_deg ?? null;
    const kinLeanDeg = comp.kinematic_roll_contact_clearance_deg ?? null;
    const busKw = mt.hover_bus_power_65pct_derived_trim_kw ?? null;
    const idealKw = mt.ideal_oge_hover_power_derived_trim_kw ?? null;

    const metrics = [
      ['Solver', `${Math.round(simHz)} Hz ${integrator}`],
      ['Loaded Mass', mass !== null ? `${Number(mass).toFixed(2)} kg` : '—'],
      [
        'Derived CG (X,Z)',
        Array.isArray(cg) ? `(${Number(cg[0]).toFixed(3)}, ${Number(cg[2]).toFixed(3)}) m` : '—',
      ],
      [
        'Ixx / Iyy / Izz',
        inertiaObj.Ixx !== undefined
          ? `${Number(inertiaObj.Ixx).toFixed(1)} / ${Number(inertiaObj.Iyy).toFixed(1)} / ${Number(inertiaObj.Izz).toFixed(1)}`
          : '—',
      ],
      [
        'Lean Clearance',
        leanDeg !== null
          ? `${Number(leanDeg).toFixed(1)}°${kinLeanDeg !== null ? ` (${Number(kinLeanDeg).toFixed(1)}° kin)` : ''}`
          : '—',
      ],
      [
        'Hover Ideal / Bus',
        idealKw !== null && busKw !== null
          ? `${Number(idealKw).toFixed(1)} / ${Number(busKw).toFixed(1)} kW`
          : '—',
      ],
      [
        'MuJoCo Version',
        this.physicsRegister.mujoco_version ? `v${this.physicsRegister.mujoco_version}` : '—',
      ],
      [
        'Visual↔Phys Parity',
        parity.passed !== undefined
          ? `${parity.passed ? 'BIT-EXACT' : 'DIFF'} (Δq=${Number(parity.trajectory_max_qpos_diff ?? 0).toExponential(0)})`
          : '—',
      ],
    ];

    summaryEl.innerHTML = `<div class="physics-metrics">${metrics
      .map(([k, v]) => `<div class="physics-metric"><span>${k}</span><strong>${v}</strong></div>`)
      .join('')}</div>`;

    const gatesObj = ver.gates || occ.gates || {};
    const gateList = Array.isArray(gatesObj)
      ? gatesObj
      : Object.entries(gatesObj).map(([k, v]) => ({
          gate_id: k,
          ...(typeof v === 'object' ? v : { summary: String(v) }),
        }));

    const allPass = gateList.length > 0 && gateList.every((g) => g.passed === true || g.status === 'PASS');
    tag.textContent = gateList.length === 0 ? 'LOADED' : allPass ? 'G01–G05 PASS' : 'CHECK GATES';
    tag.className = `tag ${allPass ? 'pass' : ''}`;

    gatesEl.innerHTML = '';
    for (const g of gateList) {
      const passed = g.passed === true || g.status === 'PASS';
      const card = document.createElement('div');
      card.className = 'gate-card';
      card.innerHTML = `
        <div class="gate-head">
          <span class="gate-title">${g.gate_id || g.id || 'GATE'} &middot; ${g.title || ''}</span>
          <span class="gate-pill ${passed ? 'pass' : 'fail'}">${passed ? 'PASS' : 'FAIL'}</span>
        </div>
        <p class="gate-summary">${g.summary || ''}</p>
      `;
      gatesEl.appendChild(card);
    }
  }

  _setLoadingState(visible, title = '', subtext = '') {
    const overlay = document.getElementById('loading-overlay');
    if (!overlay) return;
    overlay.classList.toggle('hidden', !visible);
    if (title) {
      const el = document.getElementById('loading-message');
      if (el) el.textContent = title;
    }
    if (subtext) {
      const el = document.getElementById('loading-subtext');
      if (el) el.textContent = subtext;
    }
  }

  _setStatusPill(kind, label) {
    const pill = document.getElementById('status-pill');
    if (!pill) return;
    pill.className = `status-pill ${kind}`;
    pill.textContent = label;
  }

  _showError(visible, title = '', detail = '') {
    const banner = document.getElementById('error-banner');
    if (!banner) return;
    banner.hidden = !visible;
    if (visible) {
      const t = document.getElementById('error-title');
      const d = document.getElementById('error-detail');
      if (t) t.textContent = title;
      if (d) d.textContent = detail;
    }
  }

  _bindUI() {
    document.querySelectorAll('.model-tab').forEach((btn) => {
      btn.addEventListener('click', () => this.loadModel(btn.dataset.model));
    });

    document.querySelectorAll('.cam-btn').forEach((btn) => {
      btn.addEventListener('click', () => this.setCamera(btn.dataset.cam, true));
    });

    document.getElementById('slider-steer')?.addEventListener('input', (e) => {
      this.setArticulation({ steerDeg: parseFloat(e.target.value) });
    });
    document.getElementById('slider-susp-f')?.addEventListener('input', (e) => {
      this.setArticulation({ suspF: parseFloat(e.target.value) });
    });
    document.getElementById('slider-susp-r')?.addEventListener('input', (e) => {
      this.setArticulation({ suspR: parseFloat(e.target.value) });
    });
    document.getElementById('slider-wheel-spin')?.addEventListener('input', (e) => {
      this.setArticulation({ wheelSpin: parseFloat(e.target.value) });
    });
    document.getElementById('slider-hover')?.addEventListener('input', (e) => {
      this.setArticulation({ hoverM: parseFloat(e.target.value) });
    });

    document.querySelectorAll('.hover-presets .btn-chip').forEach((btn) => {
      btn.addEventListener('click', () => {
        this.setArticulation({ hoverM: parseFloat(btn.dataset.hover) });
      });
    });

    document.getElementById('btn-reset-pose')?.addEventListener('click', () => {
      this.setArticulation({
        steerDeg: 0,
        suspF: 0,
        suspR: 0,
        hoverM: 0,
        wheelSpin: 0,
        wheelSpinDeg: 0,
      });
    });

    document.getElementById('toggle-bloom')?.addEventListener('change', (e) => {
      this.setVisualOptions({ bloom: e.target.checked });
    });
    document.getElementById('toggle-grid')?.addEventListener('change', (e) => {
      this.setVisualOptions({ grid: e.target.checked });
    });
    document.getElementById('toggle-wireframe')?.addEventListener('change', (e) => {
      this.setVisualOptions({ wireframe: e.target.checked });
    });
    document.getElementById('toggle-turntable')?.addEventListener('change', (e) => {
      this.setVisualOptions({ turntable: e.target.checked });
    });

    document.querySelectorAll('[data-theme-set]').forEach((btn) => {
      btn.addEventListener('click', () => this.applyTheme(btn.dataset.themeSet));
    });

    document.getElementById('btn-reload')?.addEventListener('click', () => {
      this.reloadData();
      this.loadModel(this.activeModelKey);
    });

    document.getElementById('btn-retry-load')?.addEventListener('click', () => {
      this.loadModel(this.activeModelKey);
    });

    document.getElementById('anim-select')?.addEventListener('change', (e) => {
      if (e.target.value) this.selectAnimation(e.target.value, this.animPlaying);
    });
    document.getElementById('btn-anim-play')?.addEventListener('click', () => {
      if (!this.mixer || !this.activeAction) return;
      this.animPlaying = !this.animPlaying;
      this.activeAction.paused = !this.animPlaying;
      const btn = document.getElementById('btn-anim-play');
      if (btn) btn.textContent = this.animPlaying ? 'Pause' : 'Play';
      this._dirty = true;
    });
    document.getElementById('btn-anim-stop')?.addEventListener('click', () => {
      this.stopAnimation();
    });
    document.getElementById('slider-anim-scrub')?.addEventListener('input', (e) => {
      if (!this.activeAction) return;
      const dur = this.activeAction.getClip().duration;
      this.setAnimationTime(parseFloat(e.target.value) * dur);
    });

    document.getElementById('btn-toggle-sidebar')?.addEventListener('click', (e) => {
      const sb = document.getElementById('inspector-sidebar');
      if (!sb) return;
      const collapsed = sb.classList.toggle('collapsed');
      e.target.textContent = collapsed ? 'Show UI' : 'Hide UI';
      this._handleResize();
    });
  }

  setPanelCollapsed(collapsed) {
    const sb = document.getElementById('inspector-sidebar');
    const btn = document.getElementById('btn-toggle-sidebar');
    if (sb) sb.classList.toggle('collapsed', Boolean(collapsed));
    if (btn) btn.textContent = collapsed ? 'Show UI' : 'Hide UI';
    this._handleResize();
  }

  getStatus() {
    const entry = MODEL_CATALOG[this.activeModelKey] || MODEL_CATALOG.nv001_visual;
    return {
      ready: this.ready,
      activeModelKey: this.activeModelKey,
      modelLabel: entry.label,
      modelPath: entry.url,
      profileId: entry.profileId,
      loadError: this.loadError,
      cameraPreset: this.activeCameraKey,
      stats: this.modelStats,
      boundNodes: { ...this.boundNodes },
      articulation: { ...this.articulation },
      visualOptions: { ...this.visualOptions },
      animations: this.animClips.map((c) => ({ name: c.name, duration: Number(c.duration.toFixed(3)) })),
      activeClipName: this.activeClipName,
      animPlaying: this.animPlaying,
      physicsRegisterLoaded: Boolean(this.physicsRegister),
      manifestLoaded: Boolean(this.assetManifest),
    };
  }

  _exposeAPI() {
    window.NEVALDI_VIEWER = {
      loadModel: (key) => this.loadModel(key),
      setCamera: (name, instant = true) => {
        this.setCamera(name, instant);
        this._renderOnce();
        return this.getStatus();
      },
      setArticulation: (patch) => {
        this.setArticulation(patch);
        return this.getStatus();
      },
      selectAnimation: (name, play = false) => {
        this.selectAnimation(name, play);
        this._renderOnce();
        return this.getStatus();
      },
      setAnimationTime: (sec) => {
        this.setAnimationTime(sec);
        this._renderOnce();
        return this.getStatus();
      },
      stopAnimation: () => {
        this.stopAnimation();
        this._renderOnce();
        return this.getStatus();
      },
      setVisualOptions: (opts) => {
        this.setVisualOptions(opts);
        return this.getStatus();
      },
      setPanelCollapsed: (collapsed) => {
        this.setPanelCollapsed(collapsed);
        this._renderOnce();
      },
      reloadData: () => this.reloadData(),
      getStatus: () => this.getStatus(),
      renderOnce: () => this._renderOnce(),
      cameraPresets: Object.keys(CAMERA_PRESETS),
      modelKeys: Object.keys(MODEL_CATALOG),
    };
  }

  _renderOnce() {
    this._dirty = false;
    this.controls.update();
    if (this.visualOptions.bloom && !this._bloomFailed) {
      try {
        this.composer.render();
        return;
      } catch (err) {
        console.warn('[NEVALDI VIEWER] Bloom composer fallback to direct WebGL render:', err);
        this._bloomFailed = true;
      }
    }
    this.renderer.render(this.scene, this.camera);
  }

  _animate() {
    requestAnimationFrame(() => this._animate());
    const dt = Math.min(this._clock.getDelta(), 0.05);

    let needsRender = this._dirty || this._controlsActive;

    if (this.mixer && this.animPlaying) {
      this.mixer.update(dt);
      this._syncAnimReadout();
      needsRender = true;
    }

    if (this.visualOptions.turntable) {
      const offset = this.camera.position.clone().sub(this.controls.target);
      offset.applyAxisAngle(new THREE.Vector3(0, 1, 0), dt * 0.35);
      this.camera.position.copy(this.controls.target).add(offset);
      needsRender = true;
    }

    let needsArticulationUpdate = false;
    if (!this.animPlaying) {
      if (this.articulation.wheelSpin > 0.01) {
        this.articulation.wheelAngleRad =
          (this.articulation.wheelAngleRad + this.articulation.wheelSpin * dt) % (Math.PI * 2);
        needsArticulationUpdate = true;
      }
      if (this.articulation.hoverM > 0.005) {
        this._hoverPulseTime += dt;
        needsArticulationUpdate = true;
      }
    }

    if (needsArticulationUpdate) {
      this._applyArticulationTransforms();
      needsRender = true;
    }

    if (needsRender) {
      this._renderOnce();
    }
  }
}

new NevaldiInspectionStudio();
