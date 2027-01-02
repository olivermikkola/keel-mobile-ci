import Matter from 'matter-js';
window.Matter = Matter;
const Keel = window.Keel ||= {};
Keel.physics = (canvas, setup) => {
  const engine=Matter.Engine.create();
  const render=Matter.Render.create({canvas,engine,options:{width:canvas.width,height:canvas.height,
    wireframes:false,background:'transparent',pixelRatio:1}});
  setup(engine.world,Matter);
  let frame=0, last=0, accumulated=0;
  function tick(now) {
    accumulated+=last?Math.min(now-last,80):0;
    last=now;
    while(accumulated>=1000/60) {
      Matter.Engine.update(engine,1000/60);
      accumulated-=1000/60;
    }
    Matter.Render.world(render);
    frame=requestAnimationFrame(tick);
  }
  frame=requestAnimationFrame(tick);
  return {engine, stop(){ cancelAnimationFrame(frame); Matter.Engine.clear(engine); }};
};
