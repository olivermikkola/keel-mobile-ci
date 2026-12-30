import Chart from 'chart.js/auto';
window.Chart = Chart;
if (matchMedia('(prefers-color-scheme: dark)').matches) {
  Chart.defaults.color='#d0e7e1';
  Chart.defaults.borderColor='#395048';
}
const Keel = window.Keel ||= {};
function draw(canvas, config) {
  Chart.getChart(canvas)?.destroy();
  return new Chart(canvas,config);
}
Keel.chart = (canvas, labels, values, type='bar') => draw(canvas, {
  type, data:{labels, datasets:[{data:values, borderColor:'#137969', backgroundColor:'#38ae95', borderRadius:5}]},
  options:{animation:false, plugins:{legend:{display:false}}, scales:{y:{beginAtZero:true}}}
});
Keel.plot = (canvas, f, min=-6, max=6) => {
  if (!Number.isFinite(min) || !Number.isFinite(max) || max<=min) throw Error('Choose a finite increasing interval');
  const data = Array.from({length:401},(_,i)=>{
    const x = min+(max-min)*i/400, y = f(x);
    return {x, y:Number.isFinite(y)?y:null};
  });
  return draw(canvas,{type:'line', data:{datasets:[{data,borderColor:matchMedia('(prefers-color-scheme: dark)').matches?'#72d9bd':'#167868',pointRadius:0,borderWidth:2}]},
    options:{animation:false,plugins:{legend:{display:false}},scales:{x:{type:'linear'}},
      interaction:{mode:'nearest',axis:'x',intersect:false}}});
};

// A small local model can supply just the series. All values remain editable.
customElements.define('keel-chart', class extends HTMLElement {
  connectedCallback() {
    this.style.display='block';
    const labels=(this.getAttribute('labels')||'').split(',').map(s=>s.trim());
    const raw=(this.getAttribute('values')||'').split(',');
    const values=raw.map(Number);
    if(labels.length>64 || labels.length!==values.length || labels.some(s=>!s) ||
       raw.some(s=>!s.trim()) || values.some(n=>!Number.isFinite(n)||Math.abs(n)>1e12)){
      this.textContent='Use one number per label, up to 64 values.';return;
    }
    const root=this.shadowRoot||this.attachShadow({mode:'open'});
    const frame=document.createElement('div'), canvas=document.createElement('canvas');
    frame.append(canvas);
    root.replaceChildren(frame);
    this.chart=Keel.chart(canvas,labels,values);
    const limit=Math.max(1,...values.map(Math.abs))*2;
    labels.forEach((name,i)=>{
      const label=document.createElement('label'), text=document.createElement('span');
      const slider=document.createElement('input');
      slider.type='range';slider.min=values.some(n=>n<0)?-limit:0;slider.max=limit;
      slider.step='any';slider.value=values[i];
      slider.style.cssText='display:block;width:100%;height:44px;accent-color:#137969';
      slider.setAttribute('aria-label',name);
      text.textContent=name+' · '+values[i];
      slider.oninput=()=>{
        const n=Number(Number(slider.value).toFixed(3));
        text.textContent=name+' · '+n;
        this.chart.data.datasets[0].data[i]=n;
        this.chart.update('none');
      };
      label.append(text,slider);root.append(label);
    });
  }
  disconnectedCallback(){this.chart?.destroy()}
});
