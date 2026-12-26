'use strict';
// Made by build.py from the app's own code. Change web/index.html, not this file.
const $=id=>document.getElementById(id), W=128, H=64, TAU=Math.PI*2;
const clamp=(v,a,b)=>Math.min(b,Math.max(a,v));
const screenCanvas=()=>{const c=document.createElement('canvas');c.width=W;c.height=H;return c};
/* ---------- Face parts. Each eye draws around 0,0; s is -1 for the left eye, 1 for the right ---------- */
const rr=(c,x,y,w,h,r)=>{c.beginPath();c.roundRect(x,y,w,h,Math.max(0,Math.min(r,w/2,h/2)));c.fill()};
const line=(c,w,f)=>{c.lineWidth=w;c.lineCap=c.lineJoin='round';c.beginPath();f();c.stroke()};
const heart=c=>{c.beginPath();c.moveTo(0,13);c.bezierCurveTo(-22,-2,-11,-18,0,-7);c.bezierCurveTo(11,-18,22,-2,0,13);c.fill()};
const cut=(c,f)=>{c.save();c.fillStyle='#000';f();c.restore()};
const EYES={
  round:['Classic',c=>rr(c,-9,-13,18,26,9)],
  big:['Big',c=>{c.beginPath();c.arc(0,0,14,0,TAU);c.fill();cut(c,()=>{c.beginPath();c.arc(4,-5,4,0,TAU);c.fill()})}],
  happy:['Happy',c=>line(c,6,()=>c.arc(0,6,11,Math.PI*1.08,Math.PI*1.92))],
  love:['Love',c=>heart(c)],
  star:['Star',c=>{c.beginPath();for(let i=0;i<10;i++){const r=i%2?6:15,a=i*Math.PI/5-Math.PI/2;c.lineTo(r*Math.cos(a),r*Math.sin(a))}c.fill()}],
  angry:['Angry',(c,s)=>{rr(c,-11,-12,22,24,9);cut(c,()=>{c.beginPath();c.moveTo(-16*s,0);c.lineTo(-16*s,-18);c.lineTo(16*s,-18);c.lineTo(16*s,-14);c.fill()})}],
  sad:['Sad',(c,s)=>{rr(c,-11,-12,22,24,9);cut(c,()=>{c.beginPath();c.moveTo(16*s,0);c.lineTo(16*s,-18);c.lineTo(-16*s,-18);c.lineTo(-16*s,-14);c.fill()})}],
  sleepy:['Sleepy',c=>line(c,5,()=>c.arc(0,-4,11,Math.PI*.12,Math.PI*.88))],
  wink:['Wink',(c,s)=>s<0?rr(c,-9,-13,18,26,9):line(c,5,()=>{c.moveTo(-10,0);c.lineTo(10,0)})],
  dizzy:['Dizzy',c=>line(c,4,()=>{c.moveTo(-9,-9);c.lineTo(9,9);c.moveTo(9,-9);c.lineTo(-9,9)})],
  scared:['Scared',c=>{c.beginPath();c.arc(0,0,14,0,TAU);c.fill();cut(c,()=>{c.beginPath();c.arc(0,0,11.5,0,TAU);c.fill()});c.beginPath();c.arc(0,1,3.4,0,TAU);c.fill()}],
  robot:['Robot',c=>rr(c,-12,-9,24,18,2)],
  cat:['Cat',c=>{c.beginPath();c.ellipse(0,0,14,12,0,0,TAU);c.fill();cut(c,()=>{c.beginPath();c.ellipse(0,0,3,10,0,0,TAU);c.fill()})}]
};
const MOUTHS={
  none:['None',()=>{}],
  smile:['Smile',c=>line(c,3,()=>c.arc(0,-5,9,Math.PI*.15,Math.PI*.85))],
  open:['Laugh',c=>{c.beginPath();c.arc(0,-3,9,0,Math.PI);c.fill()}],
  frown:['Frown',c=>line(c,3,()=>c.arc(0,9,8,Math.PI*1.18,Math.PI*1.82))],
  o:['Ooh',c=>line(c,3,()=>c.ellipse(0,1,4,5,0,0,TAU))],
  wobble:['Wobbly',c=>line(c,3,()=>{c.moveTo(-14,1);for(let x=-14;x<=14;x++)c.lineTo(x,1+Math.sin(x*.9)*3)})],
  flat:['Flat',c=>line(c,3,()=>{c.moveTo(-7,1);c.lineTo(7,1)})],
  cat:['Cat',c=>line(c,2.5,()=>{c.arc(-5,-1,5,0,Math.PI);c.moveTo(10,-1);c.arc(5,-1,5,0,Math.PI)})],
  tongue:['Tongue',c=>{line(c,3,()=>{c.moveTo(-10,-2);c.lineTo(10,-2)});rr(c,0,-1,8,9,4)}]
};
const EXTRAS={
  none:['None',()=>{}],
  blush:['Blush',c=>{for(const s of[-1,1])for(let i=0;i<3;i++)line(c,2,()=>{const x=64+s*52+(i-1)*5;c.moveTo(x+1,42);c.lineTo(x-2,47)})}],
  glasses:['Glasses',(c,f)=>{for(const s of[-1,1])line(c,2,()=>c.roundRect(64+s*f.gap-17,10,34,36,10));line(c,2,()=>{c.moveTo(64-f.gap+17,24);c.lineTo(64+f.gap-17,24)})}],
  mustache:['Mustache',c=>{for(const s of[-1,1]){c.beginPath();c.moveTo(64,45);c.bezierCurveTo(64+s*8,40,64+s*16,44,64+s*24,41);c.bezierCurveTo(64+s*20,54,64+s*6,54,64,48);c.fill()}}],
  whiskers:['Whiskers',c=>{for(const s of[-1,1])for(let i=-1;i<2;i++)line(c,2,()=>{c.moveTo(64+s*44,46+i*4);c.lineTo(64+s*61,46+i*8)})}],
  tear:['Tear',(c,f,t)=>{const y=46+(t*14)%16,x=64+f.gap;c.beginPath();c.moveTo(x,y-6);c.quadraticCurveTo(x+7,y+4,x,y+5);c.quadraticCurveTo(x-7,y+4,x,y-6);c.fill()}],
  zzz:['Zzz',(c,f,t)=>{for(let i=0;i<3;i++)if((t*1.2%4)>i){c.font=`bold ${9+i*3}px sans-serif`;c.textAlign='center';c.fillText('Z',98+i*10,20-i*4)}}],
  brows:['Brows',(c,f)=>{for(const s of[-1,1])line(c,4,()=>{c.moveTo(64+s*(f.gap-10),9);c.lineTo(64+s*(f.gap+8),5)})}]
};
/* ---------- Moves: t in seconds → [arm on left, arm on right, body, head], -1..1, arms +1 = up ---------- */
const S=(t,hz)=>Math.sin(t*TAU*hz);
const MOVES={
  still:['Still',()=>[0,0,0,0]],
  breathe:['Breathe',t=>[S(t,.25)*.18,S(t,.25)*.18,S(t,.12)*.15,S(t,.09)*.2]],
  wave:['Wave',t=>[-.2,.7+S(t,1.3)*.3,.1,.25+S(t,.4)*.1]],
  dance:['Dance',t=>[S(t,1),-S(t,1),S(t,.5)*.9,-S(t,.5)*.8]],
  cheer:['Cheer',t=>[.65+S(t,1.6)*.35,.65+S(t,1.6)*.35,S(t,.8)*.3,S(t,.8)*.3]],
  no:['No no',t=>[-.2,-.2,0,S(t,1.1)*.9]],
  look:['Look round',t=>[0,0,S(t,.18)*.6,S(t,.18)]],
  march:['March',t=>[S(t,1.2)*.8,-S(t,1.2)*.8,S(t,1.2)*.25,0]],
  hug:['Hug',t=>[.45+S(t,.35)*.35,.45+S(t,.35)*.35,S(t,.18)*.3,.2]],
  shy:['Shy',t=>[-.5,-.5,.5+S(t,.3)*.2,-.8+S(t,.4)*.12]],
  wiggle:['Wiggle',t=>[S(t,1.4)*.3,S(t,1.4)*.3,S(t,1.4)*.8,-S(t,1.4)*.4]],
  panic:['Panic',t=>[.7+S(t,2.6)*.3,.7-S(t,2.6)*.3,S(t,1.7)*.6,-S(t,2.1)*.7]],
  pose:['My pose',(t,m)=>m.pose]
};

const base=()=>({kind:'face',eyes:'round',mouth:'none',extra:'none',size:1,gap:30,alive:true,text:'Hi!',px:'',clock12:false,secs:false,move:'breathe',sound:'none',speed:1,big:.8,pose:[0,0,0,0]});
const pack=c=>{const d=c.getContext('2d').getImageData(0,0,W,H).data,fb=new Uint8Array(1024);
  for(let y=0;y<H;y++)for(let x=0;x<W;x++)if(d[(y*W+x)*4]>127)fb[(y>>3)*W+x]|=1<<(y&7);return fb};
function paintBits(c,fb,color=[255,255,255]){const x=c.getContext('2d'),im=x.createImageData(W,H),d=new Uint32Array(im.data.buffer),on=(0xff000000|color[2]<<16|color[1]<<8|color[0])>>>0;
  for(let y=0,i=0;y<H;y++)for(let q=0;q<W;q++,i++)d[i]=fb[(y>>3)*W+q]>>(y&7)&1?on:0xff000000;x.putImageData(im,0,0)}

/* The clock: every character gets a cell as wide as a 0, so nothing jumps about when the time changes. */
function drawClock(c,m,d){
  const two=n=>String(n).padStart(2,'0'),h=d.getHours(),hh=m.clock12?String(h%12||12):two(h),mm=two(d.getMinutes()),ss=two(d.getSeconds()),ap=h<12?'AM':'PM';
  const font=s=>{c.font=`800 ${s}px ui-rounded,system-ui,sans-serif`},cell=s=>{font(s);return Math.ceil(c.measureText('0').width)};
  const chars=(s,x,y,size)=>{const w=cell(size);c.textAlign='center';[...s].forEach((ch,i)=>c.fillText(ch,x+w*(i+.5),y));return w*s.length};
  const small=m.secs?16:12;font(11);const side=m.secs?cell(16)*2:m.clock12?Math.ceil(c.measureText(ap).width):0;
  let size=38;const total=()=>cell(size)*(hh.length+2)+10+(side?5+side:0);while(size>20&&total()>124)size-=2;
  c.textBaseline='middle';let x=Math.round((W-total())/2);
  x+=chars(hh,x,34,size);if(d.getMilliseconds()<500){const r=Math.max(2,size/14);for(const y of[27,41]){c.beginPath();c.arc(x+5,y,r,0,TAU);c.fill()}}
  x+=10+chars(mm,x+10,34,size)+5;
  if(m.secs)chars(ss,x,34+(size-small)*.3,small);
  if(m.clock12){font(11);c.textAlign='left';c.fillText(ap,x,m.secs?34-size*.3:34+(size-12)*.3)}
}

const unb64=()=>new Uint8Array(1024);
function drawFace(canvas,m,t){
  const c=canvas.getContext('2d',{willReadFrequently:true});
  c.setTransform(1,0,0,1,0,0);c.fillStyle='#000';c.fillRect(0,0,W,H);c.fillStyle=c.strokeStyle='#fff';
  if(m.kind==='draw'){paintBits(canvas,unb64(m.px));return}
  if(m.kind==='clock'){drawClock(c,m,new Date());return}
  if(m.kind==='words'){
    const s=m.text||' ';c.textBaseline='middle';c.textAlign='left';
    let size=40;const font=()=>{c.font=`800 ${size}px ui-rounded,system-ui,sans-serif`};font();
    while(size>24&&c.measureText(s).width>120){size-=2;font()}
    const w=c.measureText(s).width;
    c.fillText(s,w<=120?(W-w)/2:W-(t*45)%(w+W),34);return}
  let blink=1,lx=0,ly=0;
  if(m.alive&&t>0){const b=t%3.7;if(b<.22)blink=Math.max(.08,Math.abs(b-.11)/.11);
    const k=Math.floor(t/2.3);lx=[0,0,5,0,-5,0,3][k%7];ly=[0,0,0,-2,0,0,2][k%7]}
  const hasMouth=m.mouth!=='none';
  for(const s of[-1,1]){c.save();c.translate(64+s*m.gap+lx,(hasMouth?27:32)+ly);c.scale(m.size,m.size*blink);(EYES[m.eyes]||EYES.round)[1](c,s);c.restore()}
  c.save();c.translate(64+lx*.6,m.extra==='mustache'?58:51);(MOUTHS[m.mouth]||MOUTHS.none)[1](c);c.restore();
  c.save();(EXTRAS[m.extra]||EXTRAS.none)[1](c,m,t);c.restore();
}

/* ---------- Robot preview ---------- */
const face=screenCanvas(), glow=screenCanvas(), robot=$('robot');
function drawRobot(p){
  const r=robot.getBoundingClientRect(),d=light?1:devicePixelRatio||1,w=Math.round(r.width*d),h=Math.round(r.height*d);
  if(!w||!h)return;
  if(robot.width!==w||robot.height!==h){robot.width=w;robot.height=h}
  const c=robot.getContext('2d');c.setTransform(1,0,0,1,0,0);c.clearRect(0,0,w,h);
  const desk=h*.8;c.fillStyle='#ffca4d';c.fillRect(0,desk,w,h-desk);
  const k=Math.min(w/480,h/560);c.translate(w/2,desk+18*k);c.scale(k,k);
  const [al,ar,body,head]=p,shell='#f7fafc',shade='#dbe5ec',blue='#4d9fdc';
  c.fillStyle='#e0a92c';c.beginPath();c.ellipse(0,8,120,17,0,0,TAU);c.fill();
  c.fillStyle=blue;rr(c,-74,-26,148,32,16);
  const bx=body*12;
  const arm=(s,up)=>{c.save();c.translate(s*84+bx,-138);c.rotate(-s*(up*1.15+.1));   // outward and up
    c.fillStyle=blue;c.beginPath();c.arc(0,0,20,0,TAU);c.fill();c.fillStyle=shell;
    c.rotate(s*-.25);rr(c,-15,-6,30,82,15);c.fillStyle=shade;rr(c,-15,54,30,22,11);c.restore()};
  arm(-1,al);arm(1,ar);
  c.fillStyle=shell;c.beginPath();c.moveTo(-60+bx,-172);c.quadraticCurveTo(-98,-60,-68,-18);c.lineTo(68,-18);c.quadraticCurveTo(98,-60,60+bx,-172);c.fill();
  c.fillStyle=shade;c.beginPath();c.ellipse(bx*2,-84,30,30,0,0,TAU);c.fill();c.fillStyle=blue;c.beginPath();c.arc(bx*2,-84,11,0,TAU);c.fill();
  const hx=bx+head*16;c.save();c.translate(hx,-268);c.rotate(head*.05);
  c.fillStyle=blue;rr(c,-150-head*8,-40,34,80,16);rr(c,116-head*8,-40,34,80,16);
  c.fillStyle=shell;rr(c,-136,-104,272,208,88);
  c.fillStyle='#0f1726';rr(c,-112+head*14,-70,224,136,52);
  c.imageSmoothingEnabled=false;c.globalCompositeOperation='lighter';c.drawImage(glow,-96+head*18,-50,192,96);c.restore();
}

// the game, without its sounds and scores
const best={climb:1e9},note1=()=>{},scream=()=>{},store=()=>{},SFX={};
const put=(c,s,x,y,size,align='left')=>{c.font=`800 ${size}px ui-rounded,system-ui,sans-serif`;c.textAlign=align;c.textBaseline='middle';c.fillText(s,x,y)};
function ghoul(c,x,y,k,open){   // a pale face with hollow eyes; open = how wide the mouth is
  c.save();c.translate(x,y);c.scale(k,k);c.fillStyle='#fff';c.beginPath();c.moveTo(-17,-6);c.bezierCurveTo(-19,-24,19,-24,17,-6);c.bezierCurveTo(16,8,11,12,9,18+open*9);c.lineTo(-9,18+open*9);c.bezierCurveTo(-11,12,-16,8,-17,-6);c.fill();
  c.fillStyle='#000';for(const s of[-1,1]){c.beginPath();c.ellipse(s*7.5,-6,4.6,6.2,s*.25,0,TAU);c.fill()}
  c.beginPath();c.ellipse(0,9+open*5,5+open*2.5,2.5+open*8,0,0,TAU);c.fill();
  c.fillStyle='#fff';for(const s of[-1,1]){c.beginPath();c.arc(s*7.5,-5,1.4,0,TAU);c.fill()}
  for(let i=-2;i<3;i++){const w=1.3,t=9+open*5-(2.5+open*8)*.95,b=9+open*5+(2.5+open*8)*.95;c.beginPath();c.moveTo(i*2.6-w,t);c.lineTo(i*2.6+w,t);c.lineTo(i*2.6,t+2+open*4);c.fill();c.beginPath();c.moveTo(i*2.6-w,b);c.lineTo(i*2.6+w,b);c.lineTo(i*2.6,b-2-open*4);c.fill()}
  c.restore()}
const GAMES={
  climb:{name:"Don't Look Down",about:"Something is climbing up after you. Pump Eilik's arms to get away.",keys:'No Eilik? Tap the space bar to climb.',rec:['climb','m'],demo:{gap:.25,h:12,step:3,intro:0},
    make:()=>({t:0,h:0,gap:1,step:0,dark:0,beat:0,lunge:5,dead:0,intro:3}),
    run(g,dt,inp){
      if(g.dead){g.dead+=dt;return}
      if(g.intro>0){g.intro-=dt;return}
      g.t+=dt;const pull=Math.min(inp.pull,140);g.h+=pull*.004;g.step+=pull*.05;
      g.lunge-=dt;if(g.lunge<-.8)g.lunge=3+Math.random()*5;
      g.gap=Math.min(1,g.gap+pull*.0005-dt*(Math.min(.4,.15+g.t*.004)+Math.max(0,g.t-60)*.003+(g.lunge<0?.22:0)));
      g.dark-=dt;if(g.dark<-4&&Math.random()<dt*.35){g.dark=.9;note1(0,.7,90,50,.2,'sawtooth')}
      g.beat-=dt;if(g.beat<=0){g.beat=.35+g.gap*.75;note1(0,.12,62,42,.5);note1(.14,.12,55,38,.35)}
      if(g.gap<=0){g.dead=.001;scream();const m=Math.floor(g.h);g.record=m>best.climb;if(g.record){best.climb=m;store()}}},
    draw(c,g){
      if(g.dead>2.2){put(c,'CAUGHT',64,18,20,'center');put(c,Math.floor(g.h)+' m',64,40,18,'center');if(g.record)put(c,'NEW BEST',64,57,10,'center');return}
      if(g.dead){const k=1+Math.min(1,g.dead/.18)*1.35,j=g.dead<1.2?3:0;ghoul(c,64+(Math.random()-.5)*j,29+(Math.random()-.5)*j,k,1);return}   // no strobing, on purpose
      const off=g.step%8,out=g.dark>0;
      if(!out){c.strokeStyle='#fff';line(c,1,()=>{for(let y=-16+(g.step*.8)%16;y<72;y+=16)for(const s of[-1,1]){c.moveTo(64+s*64,y);c.lineTo(64+s*50,y);c.moveTo(64+s*50,y);c.lineTo(64+s*50,y+16);c.moveTo(64+s*57,y);c.lineTo(64+s*57,y+8)}});
        line(c,2,()=>{for(const s of[-1,1]){c.moveTo(64+s*9,0);c.lineTo(64+s*9,64)}for(let y=off-8;y<72;y+=8){c.moveTo(55,y);c.lineTo(73,y)}});
        const a=Math.sin(g.step*.4)*4;c.fillStyle='#000';c.fillRect(57,8,14,24);c.fillStyle='#fff';c.beginPath();c.arc(64,13,4,0,TAU);c.fill();rr(c,61,17,6,9,2);line(c,2,()=>{c.moveTo(61,19);c.lineTo(56,13+a);c.moveTo(67,19);c.lineTo(72,13-a);c.moveTo(62,25);c.lineTo(58,31-a);c.moveTo(66,25);c.lineTo(70,31+a)})}
      const y=44+g.gap*44,near=1-g.gap;
      if(out){for(const s of[-1,1]){c.beginPath();c.arc(64+s*(7+near*2),Math.min(58,y-6),2+near,0,TAU);c.fill()}}
      else{c.strokeStyle='#fff';line(c,3,()=>{const r=Math.sin(g.t*9)*4;c.moveTo(48,y+10);c.lineTo(38,y-8+r);c.lineTo(54,y-18+r);c.moveTo(80,y+10);c.lineTo(90,y-8-r);c.lineTo(74,y-18-r)});ghoul(c,64,y+4,.85+near*.35,.25+near*.6)}
      if(g.intro>0){c.fillStyle='#000';c.fillRect(0,20,W,26);c.fillStyle='#fff';put(c,g.intro>1?'CLIMB!':'GO',64,33,20,'center')}
      else{c.fillStyle='#000';c.fillRect(0,0,30,12);c.fillStyle='#fff';put(c,Math.floor(g.h)+'m',2,6,10)}}},
  pong:{name:'Arm Pong',about:'Each arm is a paddle. Raise and lower them to hit the ball. First to 5 wins.',keys:'No Eilik? Left side: W and S. Right side: up and down arrows.',demo:{s:[2,3]},
    make:()=>({p:[32,32],s:[0,0],x:64,y:32,vx:44,vy:18,wait:3,won:0}),
    run(g,dt,inp){
      inp.arms.forEach((a,i)=>{g.p[i]=inp.live?32-a*24:g.p[i]+inp.push[i]*70*dt;g.p[i]=clamp(g.p[i],8,56)});
      if(g.won)return;if(g.wait>0){g.wait-=dt;return}
      g.x+=g.vx*dt;g.y+=g.vy*dt;if(g.y<2||g.y>62){g.vy=Math.abs(g.vy)*(g.y<2?1:-1);g.y=clamp(g.y,2,62)}
      const i=g.vx<0?0:1,wall=i?W-7:7;
      if((i?g.x>=wall:g.x<=wall)&&Math.abs(g.y-g.p[i])<11&&Math.abs(g.x-wall)<6){g.vx=-Math.sign(g.vx)*Math.min(100,Math.abs(g.vx)*1.07);g.vy=clamp(g.vy+(g.y-g.p[i])*3,-60,60);g.x=wall;note1(0,.06,i?660:520,i?660:520,.15,'square')}
      else if(g.x<-3||g.x>W+3){const w=g.x<0?1:0;g.s[w]++;note1(0,.3,300,140,.2);if(g.s[w]>=5){g.won=w+1;SFX.tada[1]()}Object.assign(g,{x:64,y:32,vx:w?-44:44,vy:(Math.random()-.5)*50,wait:1})}},
    draw(c,g){if(g.won){put(c,g.won===1?'LEFT':'RIGHT',64,22,22,'center');put(c,'WINS!',64,46,18,'center');return}
      for(let y=2;y<H;y+=8)c.fillRect(63,y,2,4);put(c,g.s[0],50,9,14,'center');put(c,g.s[1],78,9,14,'center');rr(c,2,g.p[0]-9,4,18,2);rr(c,W-6,g.p[1]-9,4,18,2);c.beginPath();c.arc(g.x,g.y,2.5,0,TAU);c.fill()}},
  catch:{name:'Star Catcher',about:'Stars fly in from the right. Raise and lower the arm on the right to catch them in your net, and let the rings go by.',keys:'No Eilik? Up and down arrows, or W and S.',rec:['catch','stars'],
    demo:{y:26,n:7,wait:0,things:[{x:52,y:22,v:40},{x:84,y:46,v:40,rock:1},{x:112,y:14,v:40}]},
    make:()=>({y:32,n:0,lives:3,t:0,next:.5,wait:2,things:[],over:0}),
    run(g,dt,inp){
      if(g.over){g.over+=dt;return}
      g.y=clamp(inp.live?32-inp.arms[1]*24:g.y+clamp(inp.push[0]+inp.push[1],-1,1)*80*dt,9,55);
      if(g.wait>0){g.wait-=dt;return}
      g.t+=dt;g.next-=dt;
      if(g.next<=0){g.next=Math.max(.5,1.4-g.t*.012)*(.7+Math.random()*.6);g.things.push({x:W+6,y:10+Math.random()*44,v:38+Math.min(45,g.t*.6),rock:g.t>6&&Math.random()<.28?1:0})}
      for(const s of g.things){const was=s.x;s.x-=s.v*dt;
        if(was>16&&s.x<=16&&Math.abs(s.y-g.y)<11){s.gone=1;if(s.rock){g.lives--;note1(0,.25,200,90,.2,'sawtooth')}else{g.n++;note1(0,.07,880,1320,.12)}}
        else if(s.x<-6){s.gone=1;if(!s.rock){g.lives--;note1(0,.3,300,140,.2)}}}
      g.things=g.things.filter(s=>!s.gone);
      if(g.lives<=0){g.over=.001;g.record=g.n>best.catch;if(g.record){best.catch=g.n;store()}}},
    draw(c,g){
      if(g.over){put(c,'GAME OVER',64,15,15,'center');put(c,g.n+(g.n===1?' star':' stars'),64,36,16,'center');if(g.record)put(c,'NEW BEST',64,56,10,'center');return}
      line(c,2,()=>{c.moveTo(16,g.y-9);c.lineTo(16,g.y+9);c.arc(16,g.y,9,Math.PI/2,Math.PI*1.5);c.moveTo(7,g.y);c.lineTo(0,g.y)});
      for(const s of g.things){if(s.rock)line(c,2,()=>c.arc(s.x,s.y,4,0,TAU));else{c.save();c.translate(s.x,s.y);c.scale(.42,.42);EYES.star[1](c);c.restore()}}
      put(c,g.n,64,7,11,'center');for(let i=0;i<g.lives;i++)rr(c,W-7-i*7,3,5,5,2);
      if(g.wait>0){c.fillStyle='#000';c.fillRect(0,20,W,26);c.fillStyle='#fff';put(c,'CATCH!',64,33,20,'center')}}},
  balance:{name:'Balance',about:'A ball rolls on a beam. Raise one arm and lower the other to tilt it, and keep the ball on while the wind picks up.',keys:'No Eilik? Left side: W and S. Right side: up and down arrows.',rec:['balance','seconds'],
    demo:{a:[.5,-.5],u:.4,wait:0,t:12,wind:.8},
    make:()=>({a:[0,0],u:0,v:0,t:0,wind:0,wait:2,over:0,ph:Math.random()*TAU}),
    run(g,dt,inp){
      if(g.over){g.over+=dt;return}
      g.a=g.a.map((a,i)=>clamp(inp.live?inp.arms[i]:a-inp.push[i]*1.6*dt,-1,1));
      if(g.wait>0){g.wait-=dt;return}
      g.t+=dt;const amp=Math.min(1.3,.15+g.t*.025);g.wind=amp*(Math.sin(g.t*.8+g.ph)+.5*Math.sin(g.t*2.1+g.ph*2));
      g.v+=((g.a[0]-g.a[1])*1.2+g.wind)*dt;g.v*=1-.5*dt;g.u+=g.v*dt;     // the ball rolls toward the lower arm
      if(Math.abs(g.u)>1.05){g.over=.001;note1(0,.4,400,90,.2);const n=Math.floor(g.t);g.record=n>best.balance;if(g.record){best.balance=n;store()}}},
    draw(c,g){
      if(g.over){put(c,'FELL OFF',64,15,16,'center');put(c,Math.floor(g.t)+' s',64,36,16,'center');if(g.record)put(c,'NEW BEST',64,56,10,'center');return}
      c.beginPath();c.moveTo(64,46);c.lineTo(57,62);c.lineTo(71,62);c.fill();
      c.save();c.translate(64,44);c.rotate((g.a[0]-g.a[1])*.14);line(c,3,()=>{c.moveTo(-46,0);c.lineTo(46,0)});c.beginPath();c.arc(g.u*46,-7,5,0,TAU);c.fill();c.restore();
      put(c,Math.floor(g.t)+'s',2,6,10);const w=clamp(g.wind,-1.5,1.5)*9;if(Math.abs(w)>2)line(c,2,()=>{c.moveTo(110-w,6);c.lineTo(110+w,6);c.moveTo(110+w-Math.sign(w)*4,2);c.lineTo(110+w,6);c.lineTo(110+w-Math.sign(w)*4,10)});
      if(g.wait>0){c.fillStyle='#000';c.fillRect(0,12,W,22);c.fillStyle='#fff';put(c,'STEADY!',64,23,18,'center')}}},
  quick:{name:'Quick Draw',about:'For two. Keep your arm down. When Eilik says GO, be the first to raise it. First to 3 wins.',keys:'No Eilik? Left player: W. Right player: up arrow.',
    demo:{phase:'go',s:[1,2]},
    make:()=>({s:[0,0],phase:'ready',t:1.5,base:[0,0],who:0,foul:0,won:0}),
    run(g,dt,inp){
      if(g.won)return;
      const up=[0,1].map(i=>inp.live?inp.arms[i]>g.base[i]+.35:inp.push[i]<0),first=up[0]&&up[1]?(Math.random()<.5?0:1):up[0]?0:up[1]?1:-1;
      const point=(who,foul)=>{g.who=who;g.foul=foul;g.s[who]++;g.phase='show';g.t=1.8;note1(0,.2,foul?220:660,foul?120:990,.2,foul?'sawtooth':'sine')};
      g.t-=dt;
      if(g.phase==='ready'){if(inp.live)g.base=[...inp.arms];else if(first>=0)g.t=Math.max(g.t,.6);if(g.t<=0){g.phase='wait';g.t=1.5+Math.random()*3.5}}
      else if(g.phase==='wait'){if(first>=0)point(1-first,1);else if(g.t<=0){g.phase='go';note1(0,.15,880,880,.2,'square')}}
      else if(g.phase==='go'){if(first>=0)point(first,0)}
      else if(g.t<=0){if(g.s[g.who]>=3){g.won=g.who+1;SFX.tada?.[1]()}else{g.phase='ready';g.t=1.5}}},
    draw(c,g){if(g.won){put(c,g.won===1?'LEFT':'RIGHT',64,22,22,'center');put(c,'WINS!',64,46,18,'center');return}
      put(c,g.s[0],10,9,14,'center');put(c,g.s[1],118,9,14,'center');
      if(g.phase==='ready')put(c,'ARMS DOWN',64,36,15,'center');
      else if(g.phase==='wait'){for(let i=-1;i<2;i++){c.beginPath();c.arc(64+i*14,36,3,0,TAU);c.fill()}}
      else if(g.phase==='go'){rr(c,22,16,84,40,10);c.fillStyle='#000';put(c,'GO!',64,37,30,'center');c.fillStyle='#fff'}
      else{put(c,(g.who?'RIGHT':'LEFT')+(g.foul?' +1':'!'),64,g.foul?44:36,g.foul?14:22,'center');if(g.foul)put(c,g.who?'TOO SOON, LEFT':'TOO SOON, RIGHT',64,26,11,'center')}}}
};
