// Kraterduell offline cache: the game opens without internet after the first visit.
const CACHE='kraterduell-v18';
const FILES=['./','index.html','config.js','manifest.webmanifest','fonts/exo2.woff2','fonts/orbitron.woff2','icon-192.png','icon-512.png','apple-touch-icon.png'];
self.addEventListener('install',e=>{e.waitUntil(caches.open(CACHE).then(c=>c.addAll(FILES)).then(()=>self.skipWaiting()))});
self.addEventListener('activate',e=>{e.waitUntil(caches.keys().then(ks=>Promise.all(ks.filter(k=>k!==CACHE).map(k=>caches.delete(k)))).then(()=>self.clients.claim()))});
// network first (so updates arrive), but after 4 s without an answer the cached copy is used; room links (?raum=...) share one cached page
self.addEventListener('fetch',e=>{const r=e.request;if(r.method!=='GET'||new URL(r.url).origin!==location.origin)return;
  const key=r.mode==='navigate'?new URL('index.html',self.registration.scope).href:r;
  const net=fetch(r).then(res=>{if(res&&res.ok){const cp=res.clone();caches.open(CACHE).then(c=>c.put(key,cp))}return res});
  const cached=()=>caches.match(key,{ignoreSearch:true}).then(m=>m||caches.match('index.html'));
  e.respondWith(new Promise(ok=>{let done=false;const fin=v=>{if(!done&&v){done=true;ok(v)}};
    const tm=setTimeout(()=>cached().then(fin),4000);
    net.then(res=>{clearTimeout(tm);fin(res)}).catch(()=>{clearTimeout(tm);cached().then(m=>m?fin(m):net.then(fin,()=>fin(Response.error())))})}))});
