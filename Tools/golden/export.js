// Writes the golden fixtures from the mock-up. Runs under JavaScriptCore:
//   Tools/golden/export.sh path/to/mockup.html
// The mock-up's own script is evaluated with a stub instead of the page, and a recording context
// instead of the canvas.
const html = readFile(arguments[0]), out = arguments[1], flagsOut = arguments[2];
const lines = html.split('\n');
const start = lines.indexOf('<script>'), end = lines.findIndex(l => l.startsWith('/* ---------- окно настроек'));
let src = lines.slice(start + 2, end).join('\n');
src = src.replace('const fire=(', 'let fire=(').replace('const draw=(', 'let draw=(');

const page = `
const stub=new Proxy(function(){},{get:(t,k)=>k===Symbol.toPrimitive?()=>0:k===Symbol.iterator?function*(){}:k=='matches'?()=>false:k=='length'?0:stub,set:()=>true,apply:()=>stub,has:()=>true});
const document=stub,matchMedia=()=>({matches:false}),setInterval=()=>0,setTimeout=()=>0,clearTimeout=()=>{},addEventListener=()=>{},requestAnimationFrame=()=>0,getComputedStyle=()=>stub,localStorage={getItem:()=>null,setItem(){}},devicePixelRatio=2;
`;

const tail = `
const put=(name,value)=>writeFile(out+'/'+name,JSON.stringify(value)+'\\n');
const n4=x=>+x.toFixed(4);
// a fixed row of 120 numbers instead of Math.random
let q0=12345;const SEED=Array.from({length:120},()=>{q0=(q0*1103515245+12345)%2147483648;return +(q0/2147483648).toFixed(6)});

/* light */
const recorder=()=>{const list=[];let paths=[];return{list,
 beginPath(){paths=[]},moveTo(x,y){paths.push([x,y])},lineTo(x,y){paths[paths.length-1].push(x,y)},
 // a stroke keeps the size of every line, its ends and the sums of its coordinates: small and still exact
 stroke(){list.push(['s',n4(this.lineWidth),this.strokeStyle,n4(this.globalAlpha),paths.map(p=>{let sx=0,sy=0;for(let i=0;i<p.length;i+=2){sx+=p[i];sy+=p[i+1]}return[p.length/2,n4(p[0]),n4(p[1]),n4(p[p.length-2]),n4(p[p.length-1]),n4(sx),n4(sy)]})])},
 fillRect(x,y,w,h){list.push(['r',n4(x),n4(y),n4(w),n4(h),this.fillStyle,n4(this.globalAlpha)])}}};
const SHAPES=[[1512,265,33,12,7,1],[1512,590,300,22,7,1],[160,46,14,5,3,.8]];
const COLORS=['#d97857','#ffffff','#5aaaff'];
const record=(shape,f)=>{const[W,w,h,r,fl,k]=shape,c=recorder(),g=geo(W,w,h,r,fl);f(pen(c,g,k,W),g);return c.list};
const cases=(names,times,f)=>names.flatMap(name=>SHAPES.flatMap((s,si)=>times(name).map(ms=>({effect:name,shape:si,ms,list:record(s,(p,g)=>f(name,p,g,ms))}))));
const meta={shapes:SHAPES,colors:COLORS,seed:SEED};
const bursts=cases(Object.keys(RAY),n=>[.08,.27,.46,.71,.93].map(u=>Math.round(RAY[n][1]*u)),(n,p,g,ms)=>RAY[n][2](p,ms,COLORS,SEED));
for(const[i,part]of[[1,bursts.slice(0,90)],[2,bursts.slice(90,180)],[3,bursts.slice(180)]])put('light/bursts-'+i+'.json',{...meta,cases:part});
put('light/durations.json',Object.fromEntries(Object.entries(RAY).map(([k,v])=>[k,v[1]])));
const reach=(g,i)=>i==0?g.hc:i==1?Math.min(g.L,g.hc+260):g.L;
put('light/work.json',{...meta,levels:Object.fromEntries(Object.entries(WK).map(([k,v])=>[k,[0,400,1700,5200].map(t=>n4(v[1](t)))])),
 cases:[0,1,2].flatMap(ri=>cases(Object.keys(WK).filter(n=>!['breath','still'].includes(n)),()=>[300,1234,4021],(n,p,g,ms)=>WK[n][2](p,ms,COLORS,{lim:reach(g,ri),L:g.L,th:1.5,gl:1,pr:4/7})).map(c=>({...c,reach:ri})))});
put('light/hover.json',{...meta,pointer:.37,cases:cases(Object.keys(HV).filter(n=>HV[n][1]),()=>[0,333,1111,2750,6100],(n,p,g,ms)=>HV[n][1](p,ms,.37,SEED))});
put('light/geometry.json',SHAPES.map(s=>{const g=geo(...s.slice(0,5)),points=[];for(const u of[0,.05,.1,.2,.3,.4,.5,.6,.7,.8,.9,1])for(const y of[0,4,24])for(const s of[u*g.hc,g.hc+u*(g.L-g.hc)]){const p=g.pt(s,y);points.push([s,y,...p].map(n4))}return{shape:s,length:n4(g.L),contour:n4(g.hc),points}}));

/* pixels: the svg of the mock-up as a list of [x, y, w, h, colour or 0, opacity] */
const num=(tag,name,dflt)=>{const m=tag.match(new RegExp('(?:^|[ "])'+name+'="([^"]*)"'));return m?m[1]:dflt};
const cells=svg=>{let rot=0,group=1;const list=[];for(const tag of svg.match(/<[^>]+>/g)||[]){
 if(tag.startsWith('<g')){rot=+(num(tag,'transform','rotate(0').match(/rotate\\((\\d+)/)[1]);group=+num(tag,'opacity',1)}
 else if(tag.startsWith('<rect')||tag.startsWith('<path')){const c=num(tag,'fill',0),color=c=='currentColor'?0:c,o=group*num(tag,'opacity',1);
  const add=(x,y,w,h)=>{for(let r=0;r<rot;r+=90)[x,y,w,h]=[11-y-h,x,h,w];list.push([n4(x),n4(y),n4(w),n4(h),color,o])};
  if(tag.startsWith('<rect'))add(+num(tag,'x'),+num(tag,'y'),+num(tag,'width'),+num(tag,'height'));
  else for(const m of num(tag,'d').matchAll(/M(-?[\\d.]+) (-?[\\d.]+)h([\\d.]+)v([\\d.]+)/g))add(+m[1],+m[2],+m[3],+m[4])}}
 return list};
const art1=[['crab','still'],['crab','work'],['crab','ask'],['crab','done'],['crab','err'],['mic','rec'],['mic','still'],['moff','still'],['tel',''],['doc','type'],['doc',''],['cal',''],['cal','now'],['syn','run'],['syn',''],['rock','fly'],['flag','NL'],['flag','US~'],['flag','JP~']];
// one line per frame, equal frames only once
const frames=f=>{const seen=[],index=[];for(let i=0;i<32;i++){const s=JSON.stringify(cells(f(i)));let k=seen.indexOf(s);if(k<0)k=seen.push(s)-1;index.push(k)}return{index,frames:seen.map(s=>JSON.parse(s))}};
put('pixel/art.json',art1.map(([a,m])=>({art:a,mode:m,viewBox:ART[a].v.split(' ').map(Number),...frames(f=>ART[a].d(f,m))})));
put('pixel/marks.json',Object.keys(MARK).map(k=>({mark:k,...frames(f=>MARK[k](f))})));
put('pixel/flag-colors.json',Object.fromEntries(Object.keys(FLAGS).map(c=>[c,landC(c.toUpperCase())])));

/* notch: order, bar and what a new event does */
const text=h=>h.replace(/<svg[\\s\\S]*?<\\/svg>/g,'').replace(/<[^>]+>/g,'');
const barOf=v=>{const[l,r]=barH(v);return{more:+((l.match(/<small>\\+(\\d+)/)||[0,0])[1]),icons:[...l.matchAll(/data-art="(\\w+)" data-m="([^"]*)" width="(\\d+)"/g)].map(m=>[m[1],m[2],+m[3]]),
 values:[...r.matchAll(/<em style="--c:([^"]*)">([\\s\\S]*?)<\\/em>/g)].map(m=>({color:m[1],text:text(m[2]),mark:(m[2].match(/data-mk="(\\w+)"/)||[0,''])[1]}))}};
let fired=[];fire=(n,k)=>fired.push([n,k]);draw=()=>{};
const base={...cfg},goCase=(ids,quiet,askopen,donefx,fnote)=>{Object.assign(cfg,base,{quiet,askopen,donefx,fnote});fired=[];pin=false;block=false;mode='shut';go(ids);const v=vis(),r={quiet,askopen,donefx,fnote,mode,left,active:[...act],visible:v,fired,bar:barOf(v)};Object.assign(cfg,base);return r};
const variants=ids=>[[1,1,1,1],[1,0,1,1],[0,1,1,1],[0,0,1,1],[1,1,0,0]].map(o=>goCase(ids,...o.map(Boolean)));
put('notch/mix.json',MIX.map((m,i)=>{now=m[4];re=m[5]||1;sec=Math.max(4,(now-RE().s)*60+14);return{states:m[2],now:m[4],meeting:re,results:variants(m[2])}}));
now=738;re=1;sec=754;
put('notch/single.json',Object.keys(S).map(k=>({states:[k],now,meeting:re,results:variants([k])})));
put('notch/states.json',Object.fromEntries(Object.entries(S).map(([k,s])=>[k,{part:s.a||null,order:s.o,art:s.i[0],artMode:s.i[1],motion:s.k,color:s.c,iconColor:s.ic||null,rays:s.ray||0,repeat:s.rep||null,auto:!!s.auto,time:s.time||null,then:s.then||null}])));

/* calendar: the numbers of the drawings and the texts of the lines, read back from the html of the mock-up */
const all=(h,re)=>[...h.matchAll(re)],px1=(tag,k)=>{const m=tag.match(new RegExp('[";]'+k+':(-?[\\\\d.]+)px'));return m?n4(+m[1]):null};
const boxes=(h,re)=>all(h,re).map(m=>['left','top','width','height'].map(k=>px1(m[0],k)));
const stage=h=>{const m=h.match(/data-x="([^"]*)"[^>]*><div style="width:([\\d.]+)px;height:([\\d.]+)px/);return m?{start:n4(+m[1]),width:n4(+m[2]),height:+m[3]}:{}};
const lines1=(h,re)=>all(h,re).map(m=>text(m[1].replace(/<br>/g,' ')).replace(/ +/g,' ').trim());
const VIEW={
list:h=>({lines:all(h,/<span class="t ?([^"]*)">([^<]*)<\\/span><span class="rl[\\s\\S]*?<\\/span><(?:button|span)[^>]*>([\\s\\S]*?)<\\/(?:button|span)>(?=<|$)|<span class="g">([^<]*)/g).map(m=>m[4]?m[4]:m[2]+' '+text(m[3].replace(/<br>/g,' ')).replace(/ +/g,' ').trim())}),
road:h=>({...stage(h),crab:px1((h.match(/<span class="cr"[^>]*>/)||[''])[0],'left'),items:boxes(h,/<button data-ev[^>]*>/g),lines:lines1(h,/<button data-ev[^>]*><b>[\\s\\S]*?<\\/b><span>([\\s\\S]*?)<\\/span>/g)}),
board:h=>({lines:lines1(h,/<em[^>]*>([^<]*)/g)}),
tape:h=>({...stage(h),items:boxes(h,/<button class="e [^>]*>/g),gaps:boxes(h,/<span class="gap"[^>]*>/g),lines:lines1(h,/<button class="e [^>]*><b>[\\s\\S]*?<\\/b><span>([\\s\\S]*?)<\\/span>/g)}),
radio:h=>({start:n4(+h.match(/data-x="([^"]*)"/)[1]),width:px1(h.match(/<div class="in0"[^>]*>/)[0],'width'),items:boxes(h,/<button data-ev[^>]*>/g)}),
sound:h=>({...stage(h),bars:boxes(h,/<i style="left[^>]*>/g).map(b=>[b[0],b[3]]),items:boxes(h,/<button class="hit[^>]*>/g),labels:boxes(h,/<span class="lb[^>]*>/g)}),
city:h=>({...stage(h),crab:px1((h.match(/<span class="cr"[^>]*>/)||[''])[0],'left'),items:boxes(h,/<button class="bd[^>]*>/g),labels:boxes(h,/<span class="lb[^>]*>/g),backdrop:boxes(h,/<i class="bk"[^>]*>/g)}),
space:h=>({...stage(h),items:boxes(h,/<button class="pl[^>]*>/g),sizes:all(h,/<svg width="(\\d+)" height="\\d+" viewBox="0 0 (\\d+) /g).filter(m=>m[1]!=30).map(m=>+m[2]),labels:boxes(h,/<span class="lb[^>]*>/g),sides:all(h,/text-align:(\\w+)/g).map(m=>m[1]),path:all(h,/<rect x="(\\d+)" y="(\\d+)" width="3"/g).map(m=>[+m[1],+m[2]])})};
ev=null;
put('calendar/layouts.json',{events:ALL.map(e=>({day:e.d,start:e.s,end:e.e,title:e.n,source:e.w=='job'?'work':'personal'})),
 cases:[[25,570,1],[25,615,0],[25,738,1],[25,767,1],[25,800,1],[25,800,2],[25,880,2],[25,1250,3],[26,738,1],[28,738,1]].map(([d,m,r])=>{day=d;now=m;re=r;
  return{day:d,now:d==25?m:null,meeting:r,views:Object.fromEntries(Object.keys(VIEW).map(k=>[k,VIEW[k](KAL[k][1]())]))}}),thumbnails:TH});
day=25;now=738;re=1;

/* flags as a Swift source: a string is quick to compile and needs no resource bundle inside the app */
writeFile(flagsOut,'// Made by Tools/golden/export.sh, do not edit. 16 by 12 pixels from flag-icons 7.10.0, MIT, Panayiotis Lipiridis.\\n// Every line: country code, palette, then one hexadecimal palette index for each pixel, row by row.\\nenum FlagData {\\n    static let text = """\\n'+Object.entries(FLAGS).map(([c,v])=>'    '+c+' '+v.replace('|',' ')).join('\\n')+'\\n    """\\n}\\n');
print('flags: '+Object.keys(FLAGS).length+', effects: '+Object.keys(RAY).length+'+'+Object.keys(WK).length+'+'+Object.keys(HV).length+', mixes: '+MIX.length);
`;
(0, eval)('(function(out,flagsOut){' + page + src + tail + '})')(out, flagsOut);
