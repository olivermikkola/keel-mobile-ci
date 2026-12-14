import dagre from '@dagrejs/dagre';
const Keel = window.Keel ||= {};
Keel.diagram = (container, edges) => {
  if (!Array.isArray(edges) || edges.length>80) throw Error('Use up to 80 connections');
  const g = new dagre.graphlib.Graph().setGraph({rankdir:'TB',nodesep:16,ranksep:36,marginx:6,marginy:6});
  const names = new Map();
  function node(label) {
    const key = String(label);
    if (!names.has(key)) {
      names.set(key,String(names.size));
      g.setNode(names.get(key), {label:key,width:Math.max(92,Array.from(key).length*9+28),height:38});
    }
    return names.get(key);
  }
  for (const [a,b] of edges) g.setEdge(node(a),node(b),{});
  container.replaceChildren();
  if (!g.nodeCount()) return;
  dagre.layout(g);
  function add(tag,attrs,parent=container) {
    const el = document.createElementNS('http://www.w3.org/2000/svg',tag);
    for(const [name,value] of Object.entries(attrs)) el.setAttribute(name,value);
    parent.append(el);
    return el;
  }
  const {width,height}=g.graph();
  const svg=add('svg',{viewBox:[0,0,width,height].join(' '),width:'100%',role:'img','aria-label':edges.map(e=>e.join(' to ')).join(', ')});
  svg.style.maxWidth=width+'px';
  const id='arrow'+crypto.getRandomValues(new Uint32Array(1))[0];
  const marker=add('marker',{id,markerWidth:7,markerHeight:7,refX:6,refY:3,orient:'auto'},svg);
  add('path',{d:'M0 0 L6 3 L0 6 Z',fill:'#167868'},marker);
  for(const edge of g.edges()) add('polyline',{
    points:g.edge(edge).points.map(p=>p.x+','+p.y).join(' '),fill:'none',stroke:'#167868',
    'stroke-width':1.7,'marker-end':'url(#'+id+')'},svg);
  for (const name of g.nodes()) {
    const {x,y,width,height,label}=g.node(name);
    add('rect',{x:x-width/2,y:y-height/2,width,height,rx:10,fill:'#d9f4e9',stroke:'#167868'},svg);
    add('text',{x,y:y+5,'text-anchor':'middle','font-size':14,'font-family':'system-ui',fill:'#0e463f'},svg).textContent=label;
  }
  return svg;
};

customElements.define('keel-flow', class extends HTMLElement {
  connectedCallback(){
    this.style.cssText='display:block;text-align:center';
    const steps=(this.getAttribute('steps')||'').split(',').map(s=>s.trim());
    if(steps.length<2 || steps.length>81 || steps.some(s=>!s)){
      this.textContent='Use 2–81 comma-separated steps.';return;
    }
    const root=this.shadowRoot||this.attachShadow({mode:'open'});
    Keel.diagram(root,steps.slice(1).map((s,i)=>[steps[i],s]));
  }
});
