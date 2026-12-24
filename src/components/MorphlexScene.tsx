import { useEffect, useRef, useState } from "react";
import * as THREE from "three";
import { RoundedBoxGeometry } from "three/addons/geometries/RoundedBoxGeometry.js";
import { RoomEnvironment } from "three/addons/environments/RoomEnvironment.js";

export const SCENE_DURATION = 18;
const TOKEN_COUNT = 32;

type SceneStatus = "loading" | "ready" | "fallback";

type MorphlexSceneProps = {
  stage: number;
  paused: boolean;
  rotationOffset: number;
  onRotationChange: (value: number) => void;
};

type SceneWindow = Window & {
  __SCENE_READY__?: boolean;
  __seek?: (time: number) => void;
  __MORPHLEX_SCENE_STATS__?: {
    drawCalls: number;
    triangles: number;
    entities: number;
    stage: number;
  };
};

function seededRandom(seed: number) {
  let value = seed >>> 0;
  return () => {
    value += 0x6d2b79f5;
    let result = value;
    result = Math.imul(result ^ (result >>> 15), result | 1);
    result ^= result + Math.imul(result ^ (result >>> 7), result | 61);
    return ((result ^ (result >>> 14)) >>> 0) / 4294967296;
  };
}

function tokenTarget(index: number, stage: number) {
  const progress = index / (TOKEN_COUNT - 1);
  if (stage === 0) {
    const angle = progress * Math.PI * 4;
    return new THREE.Vector3(
      (progress - 0.5) * 4.8,
      Math.sin(angle) * 0.82,
      Math.cos(angle * 0.5) * 0.5,
    );
  }
  if (stage === 1) {
    const angle = index * 0.58;
    return new THREE.Vector3(
      Math.cos(angle) * 1.95,
      (progress - 0.5) * 3.15,
      Math.sin(angle) * 1.95,
    );
  }
  if (stage === 2) {
    const group = Math.floor(index / 8);
    const local = index % 8;
    return new THREE.Vector3(
      (group % 2 === 0 ? -1 : 1) * (1.05 + (local % 2) * 0.52),
      (group < 2 ? 1 : -1) * (0.7 + Math.floor(local / 2) * 0.3),
      (local % 4) * 0.24 - 0.36,
    );
  }
  const side = index < TOKEN_COUNT / 2 ? -1 : 1;
  const local = index % (TOKEN_COUNT / 2);
  return new THREE.Vector3(
    side * (1.45 + (local % 4) * 0.38),
    (Math.floor(local / 4) - 1.5) * 0.55,
    (local % 4) * 0.28 - 0.42,
  );
}

const TOKEN_TARGETS = Array.from({ length: 4 }, (_, stage) =>
  Array.from({ length: TOKEN_COUNT }, (_, index) => tokenTarget(index, stage)),
);

function makeContactShadow() {  const canvas = document.createElement("canvas");
  canvas.width = 256;
  canvas.height = 256;
  const context = canvas.getContext("2d");
  if (context) {
    const gradient = context.createRadialGradient(128, 128, 8, 128, 128, 128);
    gradient.addColorStop(0, "rgba(0,0,0,0.48)");
    gradient.addColorStop(0.45, "rgba(0,0,0,0.18)");
    gradient.addColorStop(1, "rgba(0,0,0,0)");
    context.fillStyle = gradient;
    context.fillRect(0, 0, 256, 256);
  }
  const texture = new THREE.CanvasTexture(canvas);
  const material = new THREE.MeshBasicMaterial({
    map: texture,
    transparent: true,
    depthWrite: false,
  });
  const shadow = new THREE.Mesh(new THREE.PlaneGeometry(7.5, 7.5), material);
  shadow.rotation.x = -Math.PI / 2;
  shadow.position.y = -2.45;
  return shadow;
}

export function MorphlexScene({ stage, paused, rotationOffset, onRotationChange }: MorphlexSceneProps) {
  const hostRef = useRef<HTMLDivElement>(null);
  const stageRef = useRef(stage);
  const pausedRef = useRef(paused);
  const rotationRef = useRef(rotationOffset);
  const [status, setStatus] = useState<SceneStatus>("loading");

  useEffect(() => {
    stageRef.current = stage;
  }, [stage]);

  useEffect(() => {
    pausedRef.current = paused;
  }, [paused]);

  useEffect(() => {
    rotationRef.current = rotationOffset;
  }, [rotationOffset]);

  useEffect(() => {
    const host = hostRef.current;
    if (!host) return;

    let renderer: THREE.WebGLRenderer;
    const probe = document.createElement("canvas");
    if (!probe.getContext("webgl2")) {
      const timer = window.setTimeout(() => setStatus("fallback"), 0);
      return () => window.clearTimeout(timer);
    }
    try {
      renderer = new THREE.WebGLRenderer({
        alpha: true,
        antialias: true,
        powerPreference: "high-performance",
      });
    } catch {
      const timer = window.setTimeout(() => setStatus("fallback"), 0);
      return () => window.clearTimeout(timer);
    }

    const captureMode = new URLSearchParams(window.location.search).has("capture");
    const sceneWindow = window as SceneWindow;
    const scene = new THREE.Scene();
    scene.fog = new THREE.Fog(0x0b0b0b, 10, 23);
    const camera = new THREE.PerspectiveCamera(38, 1, 0.1, 100);
    camera.position.set(5.4, 3.4, 8.6);
    camera.lookAt(0, -0.1, 0);

    renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 1.6));
    renderer.setClearColor(0x0b0b0b, 0);
    renderer.outputColorSpace = THREE.SRGBColorSpace;
    renderer.toneMapping = THREE.ACESFilmicToneMapping;
    renderer.toneMappingExposure = 1.08;
    renderer.domElement.setAttribute("aria-hidden", "true");
    host.appendChild(renderer.domElement);

    const pmrem = new THREE.PMREMGenerator(renderer);
    const room = new RoomEnvironment();
    const environment = pmrem.fromScene(room, 0.04);
    scene.environment = environment.texture;
    room.dispose();
    pmrem.dispose();

    scene.add(new THREE.AmbientLight(0xe2e6e3, 1.25));
    const key = new THREE.DirectionalLight(0xfbfda4, 4.2);
    key.position.set(-3, 6, 4);
    scene.add(key);
    const rim = new THREE.PointLight(0x6adca2, 28, 18, 2);
    rim.position.set(3, 1, 3);
    scene.add(rim);

    const world = new THREE.Group();
    world.rotation.x = -0.08;
    scene.add(world);
    scene.add(makeContactShadow());

    const glassMaterials = [0xfbfda4, 0x6adca2, 0xe2e6e3, 0x6adca2].map(
      (color, index) =>
        new THREE.MeshPhysicalMaterial({
          color,
          metalness: 0.04,
          roughness: 0.1 + index * 0.015,
          transmission: 0.58,
          transparent: true,
          opacity: 0.34,
          thickness: 0.5,
          ior: 1.42,
          clearcoat: 1,
          clearcoatRoughness: 0.08,
          side: THREE.DoubleSide,
          depthWrite: false,
        }),
    );

    const plates = glassMaterials.map((material, index) => {
      const plate = new THREE.Mesh(
        new RoundedBoxGeometry(3.7, 0.13, 2.35, 4, 0.12),
        material,
      );
      plate.position.y = (index - 1.5) * 0.72;
      plate.rotation.y = (index - 1.5) * 0.08;
      world.add(plate);
      return plate;
    });

    const tokenGeometry = new RoundedBoxGeometry(0.38, 0.12, 0.62, 3, 0.07);
    const tokenMaterials = [0xfbfda4, 0x6adca2, 0xe2e6e3].map(
      (color) =>
        new THREE.MeshPhysicalMaterial({
          color,
          emissive: color,
          emissiveIntensity: 0.12,
          metalness: 0.12,
          roughness: 0.22,
          clearcoat: 0.85,
          clearcoatRoughness: 0.12,
        }),
    );
    const random = seededRandom(0x4d504c58);
    const tokens = Array.from({ length: TOKEN_COUNT }, (_, index) => {
      const token = new THREE.Mesh(tokenGeometry, tokenMaterials[index % 3]);
      token.userData.phase = random() * Math.PI * 2;
      token.userData.spin = (random() - 0.5) * 0.7;
      token.position.copy(tokenTarget(index, stageRef.current));
      world.add(token);
      return token;
    });

    const nucleus = new THREE.Mesh(
      new THREE.IcosahedronGeometry(0.64, 2),
      new THREE.MeshPhysicalMaterial({
        color: 0xfbfda4,
        emissive: 0xfbfda4,
        emissiveIntensity: 0.28,
        metalness: 0.18,
        roughness: 0.18,
        clearcoat: 1,
      }),
    );
    world.add(nucleus);
    const nucleusWire = new THREE.Mesh(
      new THREE.IcosahedronGeometry(0.82, 1),
      new THREE.MeshBasicMaterial({
        color: 0x6adca2,
        wireframe: true,
        transparent: true,
        opacity: 0.28,
      }),
    );
    world.add(nucleusWire);

    const ringMaterial = new THREE.MeshBasicMaterial({
      color: 0x6adca2,
      transparent: true,
      opacity: 0.19,
      depthWrite: false,
    });
    const rings = [2.55, 3.05, 3.6].map((radius, index) => {
      const ring = new THREE.Mesh(
        new THREE.TorusGeometry(radius, 0.009 + index * 0.003, 6, 128),
        ringMaterial,
      );
      ring.rotation.set(Math.PI / 2.25 + index * 0.28, index * 0.44, index * 0.3);
      world.add(ring);
      return ring;
    });

    const distantMaterial = new THREE.MeshBasicMaterial({
      color: 0x6adca2,
      transparent: true,
      opacity: 0.07,
      depthWrite: false,
    });
    const distantRings = [5.8, 7.4].map((radius, index) => {
      const ring = new THREE.Mesh(
        new THREE.TorusGeometry(radius, 0.018, 6, 128),
        distantMaterial,
      );
      ring.position.set(index === 0 ? -4 : 4, -1.5, -7 - index * 2);
      ring.rotation.x = Math.PI / 2.5;
      scene.add(ring);
      return ring;
    });

    const pointer = { x: 0, y: 0, dragX: 0, dragY: 0, dragging: false };
    const onPointerDown = (event: PointerEvent) => {
      pointer.dragging = true;
      pointer.dragX = event.clientX;
      pointer.dragY = event.clientY;
      host.setPointerCapture(event.pointerId);
      host.dataset.dragging = "true";
    };
    const onPointerMove = (event: PointerEvent) => {
      const bounds = host.getBoundingClientRect();
      pointer.x = ((event.clientX - bounds.left) / bounds.width - 0.5) * 2;
      pointer.y = ((event.clientY - bounds.top) / bounds.height - 0.5) * 2;
      if (pointer.dragging) {
        rotationRef.current += (event.clientX - pointer.dragX) * 0.008;
        onRotationChange(rotationRef.current);
        pointer.dragX = event.clientX;
        pointer.dragY = event.clientY;
      }
    };
    const onPointerUp = (event: PointerEvent) => {
      pointer.dragging = false;
      host.dataset.dragging = "false";
      if (host.hasPointerCapture(event.pointerId)) host.releasePointerCapture(event.pointerId);
    };
    const onPointerLeave = () => {
      pointer.x = 0;
      pointer.y = 0;
    };
    host.addEventListener("pointerdown", onPointerDown);
    host.addEventListener("pointermove", onPointerMove);
    host.addEventListener("pointerup", onPointerUp);
    host.addEventListener("pointercancel", onPointerUp);
    host.addEventListener("pointerleave", onPointerLeave);

    const resize = () => {
      const width = Math.max(host.clientWidth, 1);
      const height = Math.max(host.clientHeight, 1);
      renderer.setSize(width, height, false);
      camera.aspect = width / height;
      camera.fov = width < 520 ? 48 : 38;
      camera.updateProjectionMatrix();
      world.scale.setScalar(width < 520 ? 0.88 : 1);
    };
    const observer = new ResizeObserver(resize);
    observer.observe(host);
    resize();

    let animationFrame = 0;
    let previousTime = performance.now();
    let elapsed = 0;
    let firstFrame = true;
    let lastStatsUpdate = 0;

    const renderFrame = (time: number, immediate = false) => {
      const loop = (time / SCENE_DURATION) * Math.PI * 2;
      const currentStage = stageRef.current;
      const easing = immediate ? 1 : 0.075;
      tokens.forEach((token, index) => {
        token.position.lerp(TOKEN_TARGETS[currentStage]![index]!, easing);
        token.rotation.x = Math.sin(loop + token.userData.phase) * 0.2;
        token.rotation.y = token.userData.spin + currentStage * 0.12;
        token.rotation.z = Math.cos(loop + index * 0.3) * 0.12;
      });
      plates.forEach((plate, index) => {
        const targetY = currentStage === 3
          ? (index < 2 ? -0.95 : 0.95) + (index % 2) * 0.32
          : (index - 1.5) * (currentStage === 2 ? 0.55 : 0.72);
        plate.position.y = THREE.MathUtils.lerp(plate.position.y, targetY, easing);
        plate.rotation.y = (index - 1.5) * 0.08 + Math.sin(loop) * 0.035;
      });
      world.rotation.y = rotationRef.current + pointer.x * 0.2 + Math.sin(loop) * 0.18;
      world.rotation.x = -0.08 + pointer.y * 0.12 + Math.sin(loop) * 0.035;
      world.position.y = Math.sin(loop * 2) * 0.1;
      nucleus.rotation.set(loop, loop * 2, loop * 0.5);
      nucleusWire.rotation.set(Math.sin(loop) * 0.5, loop, 0);
      rings.forEach((ring, index) => {
        ring.rotation.z = index * 0.3 + loop * (index % 2 === 0 ? 1 : -1);
      });
      distantRings.forEach((ring, index) => {
        ring.rotation.z = Math.sin(loop) * (index === 0 ? 0.25 : -0.25);
      });
      renderer.render(scene, camera);

      if (time - lastStatsUpdate > 1 || immediate) {
        sceneWindow.__MORPHLEX_SCENE_STATS__ = {
          drawCalls: renderer.info.render.calls,
          triangles: renderer.info.render.triangles,
          entities: TOKEN_COUNT + plates.length + rings.length + 4,
          stage: currentStage,
        };
        lastStatsUpdate = time;
      }
      if (firstFrame) {
        firstFrame = false;
        sceneWindow.__SCENE_READY__ = true;
        window.setTimeout(() => setStatus("ready"), 0);
      }
    };

    const animate = (now: number) => {
      const frameInterval = 1000 / (pausedRef.current ? 4 : 30);
      if (now - previousTime < frameInterval) {
        animationFrame = requestAnimationFrame(animate);
        return;
      }
      const delta = Math.min((now - previousTime) / 1000, 0.05);
      previousTime = now;
      if (!pausedRef.current && !captureMode) elapsed += delta;
      renderFrame(elapsed);
      animationFrame = requestAnimationFrame(animate);
    };

    sceneWindow.__seek = (time: number) => {
      elapsed = time;
      renderFrame(time, true);
    };
    sceneWindow.__SCENE_READY__ = false;
    if (captureMode) renderFrame(0, true);
    else animationFrame = requestAnimationFrame(animate);

    return () => {
      cancelAnimationFrame(animationFrame);
      observer.disconnect();
      host.removeEventListener("pointerdown", onPointerDown);
      host.removeEventListener("pointermove", onPointerMove);
      host.removeEventListener("pointerup", onPointerUp);
      host.removeEventListener("pointercancel", onPointerUp);
      host.removeEventListener("pointerleave", onPointerLeave);
      const geometries = new Set<THREE.BufferGeometry>();
      const materials = new Set<THREE.Material>();
      scene.traverse((object) => {
        if (object instanceof THREE.Mesh) {
          geometries.add(object.geometry);
          const objectMaterials = Array.isArray(object.material) ? object.material : [object.material];
          objectMaterials.forEach((material) => materials.add(material));
        }
      });
      geometries.forEach((geometry) => geometry.dispose());
      materials.forEach((material) => {
        if (material instanceof THREE.MeshBasicMaterial && material.map) material.map.dispose();
        material.dispose();
      });
      environment.dispose();
      renderer.dispose();
      renderer.domElement.remove();
      sceneWindow.__SCENE_READY__ = false;
      delete sceneWindow.__seek;
      delete sceneWindow.__MORPHLEX_SCENE_STATS__;
    };
  }, [onRotationChange]);

  return (
    <div
      className={`morphlex-scene morphlex-scene--${status}`}
      ref={hostRef}
      aria-label="Interactive three-dimensional language prism. Drag horizontally to rotate, or use the rotation buttons."
    >
      <div className="scene-poster" aria-hidden="true">
        <i /><i /><i /><i />
        <span>M</span>
      </div>
      <span className="scene-coordinate scene-coordinate--top" aria-hidden="true">X / 04.18</span>
      <span className="scene-coordinate scene-coordinate--bottom" aria-hidden="true">PRAGMATIC FIELD / ACTIVE</span>
      {status === "fallback" && <span className="scene-fallback-note">Static 3D preview · WebGL unavailable</span>}
    </div>
  );
}
