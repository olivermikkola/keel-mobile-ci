import Foundation

extension RoomMeasurements {
    /// Recognise only the bounded export format, including the original hyphenated filenames.
    static func read(_ attachment: Attachment) -> Self? {
        guard attachment.mimeType == "text/csv", attachment.extractedText.utf8.count <= 96 * 1024,
              attachment.filename.range(of: #"^Room[-_][0-9A-Fa-f]{8}\.csv$"#, options: .regularExpression) != nil else { return nil }
        let rows = attachment.extractedText.split(whereSeparator: \.isNewline)
        guard rows.first == Substring(header), (2...257).contains(rows.count) else { return nil }
        var values: [Element] = []
        for row in rows.dropFirst() {
            let fields = row.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count == 9, let w = Double(fields[1]), let h = Double(fields[2]), let d = Double(fields[3]),
                  let x = Double(fields[4]), let y = Double(fields[5]), let z = Double(fields[6]), let a = Double(fields[7]) else { return nil }
            values.append(.init(kind: String(fields[0]), width: w, height: h, depth: d,
                                x: x, y: y, z: z, angle: a, confidence: String(fields[8])))
        }
        return try? Self(elements: values)
    }

    enum Intent { case summary, plan, html }

    static func intent(_ text: String) -> Intent? {
        guard text.utf8.count <= 300 else { return nil }
        let q = text.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
        if q.isEmpty { return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .summary : nil }
        let words = Set(q.split(separator: " ").map(String.init))
        guard words.isDisjoint(with: ["not","never","without","instead","explain","why","fit","buy","email","send","search","code","compare","calculate","change","remove","add","cost","python","sql","3d"]),
              !q.replacingOccurrences(of: "don t know", with: "").contains("don t "), !q.contains(where: \.isNumber) else { return nil }
        let floor = q.contains("floor plan") || words.contains("floorplan") || q.contains("room layout")
        let move = q.contains("drag it") || q.contains("drag the furniture") || q.contains("move furniture") || q.contains("rearrange the furniture")
        if move || (floor && (!words.isDisjoint(with: ["make","create","show","generate","build","draw","interactive","visualize","render","drag","html"]) || words.count <= 4)) {
            return words.contains("html") ? .html : .plan
        }
        if q.hasPrefix("describe my room"), q.hasSuffix("how large is everything"),
           !words.contains("suggest") { return .summary }
        guard words.isDisjoint(with: ["html","plan","design","suggest","where","how","could","would","recommend","optimize","and"]) else { return nil }
        if q.hasSuffix("based on the measurements") || q.hasSuffix("based on these measurements") ||
            q.hasPrefix("describe my room") || q.hasPrefix("describe this room") || q == "what furniture do i have" ||
            (words.count <= 8 && !words.isDisjoint(with: ["summary","summarize","analyse","analyze"]) && !words.isDisjoint(with: ["room","scan","measurements"])) {
            return .summary
        }
        return nil
    }

    var summary: String {
        let walls = elements.filter { $0.kind == "wall" }
        var lines = [String]()
        if let low = walls.map(\.height).min(), let high = walls.map(\.height).max(), low > 0 {
            let height = String(format: "%.2f", low) + (high == low ? "" : String(format: "–%.2f", high))
            lines.append("Scanned wall height is about **" + height + " m**.")
        }
        let counts = Dictionary(grouping: elements, by: \.kind)
        let names = counts.keys.sorted().prefix(16).map { kind in
            let count = counts[kind]?.count ?? 0
            return "\(count) " + kind + (count > 1 && !["storage", "stairs"].contains(kind) ? "s" : "")
        }
        lines.append("Detected " + names.joined(separator: ", ") + (counts.count > 16 ? " and more." : "."))
        let objects = elements.filter { !["wall", "window", "opening", "door"].contains($0.kind) }
        if !objects.isEmpty {
            let sizes = objects.prefix(12).map { e in
                "- " + e.kind.capitalized + String(format: " · %.2f × %.2f × %.2f m", e.width, e.depth, e.height)
            }
            lines.append("**Width × depth × height**\n" + sizes.joined(separator: "\n"))
            if objects.count > 12 { lines.append("Open the plan for all items.") }
        }
        return lines.joined(separator: "\n\n")
    }
}

extension RoomMeasurements {
    /// Only validated letter-only categories, confidence labels and finite numbers
    /// enter the page. X and Z share one scale. Heights never become floor depths.
    var planHTML: String {
        let data = elements.map { e in
            let values = [e.width,e.height,e.depth,e.x,e.z,e.angle].map { String($0) }.joined(separator: ",")
            return "['\(e.kind)',\(values),'\(e.confidence)']"
        }.joined(separator: ",")
        return #"""
        <!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>Floor plan</title>
        <style>
        :root{color-scheme:light dark;--paper:#faf9f5;--ink:#193831;--fill:#c4e5da;--accent:#106b59;--line:#ccdbd6;--panel:white;--active:#f6cb80}
        @media(prefers-color-scheme:dark){:root{--paper:#0c1516;--ink:#edf5f1;--fill:#214d47;--accent:#81e1c4;--line:#324546;--panel:#132122;--active:#765021}}
        *{box-sizing:border-box}body{margin:0 auto;padding:16px 16px 38px;max-width:680px;background:var(--paper);color:var(--ink);font:16px/1.35 system-ui}
        header,footer{display:flex;align-items:center;gap:8px;flex-wrap:wrap}strong{margin-right:auto}button,select{border:1px solid var(--line);border-radius:16px;padding:8px 13px;color:var(--accent);background:var(--panel);font:600 16px system-ui;min-height:44px}
        button:disabled{opacity:.42}select{width:100%;margin:12px 0 0}p{margin:8px 0;font-size:14px}
        svg{display:block;width:100%;height:clamp(245px,44vh,540px);border:1px solid var(--line);border-radius:20px;background:var(--panel);touch-action:none;user-select:none;-webkit-user-select:none}
        .item{cursor:grab}.item rect{fill:var(--fill);stroke:var(--accent);stroke-width:1.5;vector-effect:non-scaling-stroke}
        .picked rect{fill:var(--active);stroke:var(--ink);stroke-width:2}
        text{fill:var(--ink);font-weight:600;pointer-events:none;text-anchor:middle;dominant-baseline:central}
        #size{font-size:16px;font-variant-numeric:tabular-nums}#note{color:var(--accent)}small{display:block;margin-top:12px;opacity:.76}
        @media print{body{color:black;background:white}button,small{display:none}svg{height:390px}}
        </style>
        <header><strong id="state">As scanned</strong><button id="undo">Undo</button><button id="reset">Reset</button></header>
        <p id="help">Drag furniture to try a layout. Walls and openings stay fixed.</p>
        <svg id="map" aria-label="Measured floor plan"></svg>
        <select id="objects" aria-label="Choose a measured item"></select>
        <p id="size"></p><p id="note" aria-live="polite"></p>
        <footer><button id="rotate">Rotate 90°</button><button id="back">Restore item</button></footer>
        <small>Estimates only. Check fit and clearances by hand. Moves reset when you close the plan.</small>
        <script>
        const $=id=>document.getElementById(id), map=$('map'), menu=$('objects');
        const rows=[\#(data)], base=rows.filter(r=>r[0]==='wall').sort((a,b)=>b[1]-a[1])[0];
        const angle=(base?base[6]:0)*Math.PI/180,C=Math.cos(angle),S=Math.sin(angle);
        const counts=new Map();
        const parts=rows.map(([kind,w,h,d,x,z,a,confidence],id)=>{
          const n=(counts.get(kind)||0)+1;counts.set(kind,n);
          const name=kind[0].toUpperCase()+kind.slice(1)+(rows.filter(r=>r[0]===kind).length>1?' '+n:'');
          return {id,kind,name,w,h,d,x:x*C+z*S,y:z*C-x*S,a:a-angle*180/Math.PI,confidence,fixed:['wall','window','opening','door'].includes(kind)};
        });
        const original=parts.map(p=>({...p})), items=parts.filter(p=>!p.fixed);
        const corners=parts.flatMap(p=>{
          const t=p.a*Math.PI/180,c=Math.cos(t),s=Math.sin(t);
          return [[1,1],[1,-1],[-1,1],[-1,-1]].map(([i,j])=>[p.x+(i*p.w*c-j*p.d*s)/2,p.y+(i*p.w*s+j*p.d*c)/2]);
        });
        const xs=corners.map(v=>v[0]),ys=corners.map(v=>v[1]),left=Math.min(...xs),topY=Math.min(...ys);
        const W=Math.max(...xs)-left,H=Math.max(...ys)-topY,span=Math.max(1,W,H),pad=span*.11;
        map.setAttribute('viewBox',[left-pad,topY-pad,W+2*pad,H+2*pad].join(' '));
        function tag(parent,type,attrs){
          const el=document.createElementNS('http://www.w3.org/2000/svg',type);
          for(const [key,val] of Object.entries(attrs))el.setAttribute(key,val);
          parent.append(el);return el;
        }
        let current=items[0]||parts[0],drag=null;
        const nodes=[],history=[];
        const order=[...parts.filter(p=>p.kind==='wall'),...parts.filter(p=>p.fixed&&p.kind!=='wall'),...items.sort((a,b)=>b.w*b.d-a.w*a.d)];
        for(const p of order){
          const g=nodes[p.id]=tag(map,'g',{'data-id':p.id});
          if(p.fixed){
            tag(g,'line',{x1:-p.w/2,x2:p.w/2,y1:0,y2:0,stroke:p.kind==='wall'?'var(--ink)':'var(--panel)','stroke-width':span*.019});
            if(p.kind==='window')tag(g,'line',{x1:-p.w/2,x2:p.w/2,y1:0,y2:0,stroke:'var(--accent)','stroke-width':span*.008});
          }else{
            tag(g,'rect',{x:-p.w/2,y:-p.d/2,width:p.w,height:Math.max(p.d,.002),rx:span*.01});
            const font=Math.min(span*.04,p.w/(.62*p.name.length),p.d*.55);
            if(font>span*.024)tag(g,'text',{x:0,y:0,'font-size':font}).textContent=p.name;
          }
        }
        for(const p of [...items,...parts.filter(p=>p.fixed)])menu.add(new Option(p.name,p.id));
        if(!items.length)$('help').textContent='Select a wall or opening to check its measurements.';
        const pos=p=>[p.x,p.y,p.a],changed=p=>pos(p).some((v,i)=>Math.abs(v-pos(original[p.id])[i])>.0001);
        function remember(){history.push(parts.map(pos));if(history.length>40)history.shift()}
        function draw(){
          for(const p of parts){
            const g=nodes[p.id];g.setAttribute('transform','translate('+p.x+' '+p.y+') rotate('+p.a+')');
            g.setAttribute('class',p.fixed?'':p===current?'item picked':'item');
            if(p.fixed)g.firstChild.setAttribute('stroke',p===current?'#e09538':p.kind==='wall'?'var(--ink)':'var(--panel)');
          }
          const p=current,b=original[p.id],moved=parts.some(changed);
          menu.value=p.id;
          $('state').textContent=moved?'Trial layout':'As scanned';
          $('size').textContent=p.w.toFixed(2)+' m wide'+(p.fixed?'':' × '+p.d.toFixed(2)+' m deep')+' × '+p.h.toFixed(2)+' m high';
          $('note').textContent=changed(p)?Math.hypot(p.x-b.x,p.y-b.y).toFixed(2)+' m from scan · '+((p.a-b.a+360)%360).toFixed(0)+'° turned':'Classification confidence · '+p.confidence;
          $('back').disabled=!changed(p);$('rotate').disabled=p.fixed;$('reset').disabled=!moved;$('undo').disabled=!history.length;
        }
        const point=e=>new DOMPoint(e.clientX,e.clientY).matrixTransform(map.getScreenCTM().inverse());
        map.onpointerdown=e=>{
          const g=e.target.closest('g');if(!g||drag)return;
          current=parts[+g.dataset.id];draw();if(current.fixed)return;
          const q=point(e);drag={id:e.pointerId,x:q.x-current.x,y:q.y-current.y,started:false};map.setPointerCapture(e.pointerId);
        };
        map.onpointermove=e=>{
          if(!drag||drag.id!==e.pointerId)return;
          const q=point(e);
          if(!drag.started){remember();drag.started=true}
          current.x=Math.max(left,Math.min(left+W,q.x-drag.x));current.y=Math.max(topY,Math.min(topY+H,q.y-drag.y));draw();
        };
        map.onlostpointercapture=map.onpointerup=map.onpointercancel=e=>{if(drag&&drag.id===e.pointerId)drag=null};
        menu.onchange=()=>{current=parts[+menu.value];draw()};
        $('rotate').onclick=()=>{remember();current.a=original[current.id].a+(current.a-original[current.id].a+90)%360;draw()};
        $('back').onclick=()=>{remember();Object.assign(current,original[current.id]);draw()};
        $('reset').onclick=()=>{remember();parts.forEach(p=>Object.assign(p,original[p.id]));draw()};
        $('undo').onclick=()=>{history.pop().forEach(([x,y,a],i)=>Object.assign(parts[i],{x,y,a}));draw()};
        draw();
        </script>
        """#
    }
}
