// What people see when the game cannot start: blocked files, no WebGL 2, an old browser, a line that drops.
// usage: node broken.js <screenshot dir> (serve out/web on port 8123 first). Fails when a case gives no explanation.
const {chromium}=require('playwright');
const S=process.argv[2];
(async()=>{const b=await chromium.launch({args:['--use-gl=angle','--use-angle=swiftshader','--enable-unsafe-swiftshader','--ignore-gpu-blocklist']});
const run=async(name,prep,wait)=>{const c=await b.newContext({viewport:{width:900,height:520}});const p=await c.newPage();await prep(p);await p.goto('http://localhost:8123/');
 const t=Date.now();let txt='';while(Date.now()-t<wait){await p.waitForTimeout(700);const s=await p.evaluate(()=>({d:document.getElementById('status').style.display,n:document.getElementById('note').textContent}));txt=(s.d==='none'?'PLAYING ':'')+s.n;if(s.d==='none'||/Não foi/.test(s.n))break;}
 const ok=name==='flaky'?/^PLAYING/.test(txt):/Não foi/.test(txt);if(!ok)process.exitCode=1;console.log(ok?'ok  ':'FAIL',name,((Date.now()-t)/1000).toFixed(0)+'s\n'+txt);await p.screenshot({path:S+'/x_'+name+'.png'});await c.close();};
await Promise.all([run('nowebgl2',p=>p.addInitScript(()=>{const g=HTMLCanvasElement.prototype.getContext;HTMLCanvasElement.prototype.getContext=function(k,o){return k==='webgl2'?null:g.call(this,k,o)}}),8000),
run('nosimd',p=>p.addInitScript(()=>{WebAssembly.validate=()=>false}),8000),
run('nojs',p=>p.route('**/index.js',r=>r.abort()),6000),
run('noside',p=>p.route('**/index.side.wasm',r=>r.abort()),25000),
run('nopck',p=>p.route('**/index.pck',r=>r.abort()),25000)]);
let n=0;await run('flaky',p=>p.route(/side.wasm|pck/,r=>n++<3?r.abort():r.continue()),50000);
await b.close();})();
