import * as THREE from 'three';
import {OrbitControls} from 'three/addons/controls/OrbitControls.js';
window.THREE=THREE;
window.OrbitControls=OrbitControls;
const Keel = window.Keel ||= {};
Keel.scene = (canvas,object) => {
  const scene=new THREE.Scene();
  const bounds=new THREE.Box3().setFromObject(object);
  const sphere=bounds.getBoundingSphere(new THREE.Sphere());
  const r=sphere.radius;
  if (!Number.isFinite(r) || r<=0) throw Error('Expected a non-empty 3D object');
  const camera=new THREE.PerspectiveCamera(42,1,r/100,r*100);
  const renderer=new THREE.WebGLRenderer({canvas,antialias:true,alpha:true});
  renderer.setPixelRatio(Math.min(2,window.devicePixelRatio || 1));
  scene.add(object,new THREE.HemisphereLight(0xffffff,0x8992ad,1.9));
  const sun=new THREE.DirectionalLight(0xfff8ea,2.4);
  sun.position.set(3,5,4);
  scene.add(sun);
  const controls=new OrbitControls(camera,canvas);
  controls.target.copy(sphere.center);
  controls.minDistance=r*.25;
  controls.maxDistance=r*25;
  const draw=()=>renderer.render(scene,camera);
  function resize() {
    const width=canvas.clientWidth, height=canvas.clientHeight;
    if (!width || !height) return;
    camera.aspect=width/height;
    if (!camera.userData.framed) {
      camera.position.set(1,.75,1.4).normalize().multiplyScalar(3.2*r/Math.min(1,camera.aspect)).add(sphere.center);
      camera.userData.framed=true;
    }
    renderer.setSize(width,height,false);
    camera.updateProjectionMatrix();
    controls.update();
    draw();
  }
  if (!canvas.style.width && !canvas.style.height) {
    canvas.style.width='100%';
    canvas.style.height='min(65vh, 480px)';
  }
  const observer=new ResizeObserver(resize);
  observer.observe(canvas);
  controls.addEventListener('change',draw);
  resize();
  return {scene,camera,renderer,controls,draw,dispose(){
    observer.disconnect(); controls.dispose(); renderer.dispose();
  }};
};
