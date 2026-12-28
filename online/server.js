/* Infinimon server: accounts, saves, leaderboard, and live players. One Durable Object holds it all; the page itself is a static file. */
const enc=new TextEncoder(),hex=b=>[...new Uint8Array(b)].map(x=>x.toString(16).padStart(2,'0')).join('');
const sha=async s=>hex(await crypto.subtle.digest('SHA-256',enc.encode(s))),rnd=n=>hex(crypto.getRandomValues(new Uint8Array(n)));
const J=(o,s=200,h={})=>new Response(JSON.stringify(o),{status:s,headers:{'content-type':'application/json','cache-control':'no-store',...h}});
const no=(m,s=400)=>J({error:m},s),SAFE={'x-content-type-options':'nosniff','referrer-policy':'same-origin','x-frame-options':'DENY'};
const BAD=/fuck|shit|cunt|nigg|fagg|rape|nazi|hitler|porn|penis|vagina|bitch|whore|slut|kike|retard|pussy|admin|moderator/;
const plain=n=>n.toLowerCase().replace(/[013457_]/g,c=>({0:'o',1:'i',3:'e',4:'a',5:'s',7:'t',_:''})[c]);
const CAP=40,DAY=864e5;
export default{fetch:(q,env)=>env.GAME.get(env.GAME.idFromName('main')).fetch(q)};
export class Game{
 constructor(ctx,env){this.c=ctx;this.key=(env&&env.OWNER_KEY)||'';this.q=(s,...a)=>ctx.storage.sql.exec(s,...a).toArray();this.live=new Map();this.hits=new Map();this.next=1;this.top=null;
  for(const s of['u(id TEXT PRIMARY KEY,n TEXT,k TEXT UNIQUE,salt TEXT,h TEXT,rc TEXT,at INTEGER)','s(h TEXT PRIMARY KEY,u TEXT,at INTEGER)','sv(u TEXT PRIMARY KEY,j TEXT,at INTEGER,sid TEXT)','b(u TEXT PRIMARY KEY,q INTEGER,p INTEGER,m TEXT)'])this.q('CREATE TABLE IF NOT EXISTS '+s)}
 /* n tries per window for one key; false means slow down */
 ok(k,n,ms){const t=Date.now(),o=this.hits.get(k);if(this.hits.size>5000)this.hits.clear();if(!o||t>o.t){this.hits.set(k,{n:1,t:t+ms});return true}return++o.n<=n}
 async who(r){const t=/(?:^|; )inf=([0-9a-f]{64})/.exec(r.headers.get('cookie')||'');if(!t)return null;const h=await sha(t[1]),o=this.q('SELECT u.id,u.n,s.at FROM s JOIN u ON u.id=s.u WHERE s.h=?',h)[0];if(!o||Date.now()-o.at>90*DAY)return null;return{...o,h}}
 async start(id,extra={}){const t=rnd(32);this.q('INSERT INTO s VALUES(?,?,?)',await sha(t),id,Date.now());this.q('DELETE FROM s WHERE at<?',Date.now()-90*DAY);return J({ok:1,...extra},200,{'set-cookie':`inf=${t}; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age=7776000`})}
 /* the owner page stays off until OWNER_KEY is set as a secret in Cloudflare */
 async owner(r,ip){if(!this.ok('own'+ip,10,6e5))return'Too many tries. Wait ten minutes.';const k=decodeURIComponent(r.headers.get('x-key')||'');return this.key.length>9&&await sha(k)===await sha(this.key)?'':'That password is not right.'}
 async fetch(r){try{return await this.route(r)}catch(e){console.error(e);return no('Something went wrong. Try again.',500)}}
 async route(r){const U=new URL(r.url),p=U.pathname,ip=r.headers.get('cf-connecting-ip')||'?',post=r.method=='POST';
  if((post||p=='/api/room')&&r.headers.get('origin')!==U.origin)return no('Wrong site.',403);
  if(p.startsWith('/setup')){if(this.key.length<10)return no('Not found.',404);
   if(p=='/setup'&&!post)return new Response(SETUP.replace('{{n}}',this.q('SELECT COUNT(*) c FROM u')[0].c),{headers:{...SAFE,'content-type':'text/html; charset=utf-8','cache-control':'no-store'}});
   if(p=='/setup/remove'&&post){const er=await this.owner(r,ip);if(er)return no(er,403);const o=this.q('SELECT id FROM u WHERE k=?',(await r.text()).trim().toLowerCase())[0];if(!o)return no('No player has that name.');this.drop(o.id);return J({ok:1})}
   return no('Not found.',404)}
  if(p=='/api/signup'&&post){const{n,p:pw}=await r.json(),k=String(n).toLowerCase();if(!/^\w{3,14}$/.test(n))return no('Names are 3 to 14 letters, numbers or underscores.');if(BAD.test(k)||BAD.test(plain(k)))return no('Please pick a different name.');if(!/^[0-9a-f]{64}$/.test(pw))return no('Bad request.');if(this.q('SELECT 1 x FROM u WHERE k=?',k).length)return no('That name is taken.');if(!this.ok('new'+ip,10,36e5))return no('Too many new accounts from here. Try again in an hour.',429);
   const id=rnd(12),s=rnd(16),rc=rnd(8).toUpperCase(),h=await sha(s+pw),c=await sha(s+rc);if(this.q('SELECT 1 x FROM u WHERE k=?',k).length)return no('That name is taken.');this.q('INSERT INTO u VALUES(?,?,?,?,?,?,?)',id,n,k,s,h,c,Date.now());return this.start(id,{code:rc.match(/.{4}/g).join('-')})}
  if((p=='/api/login'||p=='/api/reset')&&post){const{n,p:pw,code}=await r.json(),k=String(n).toLowerCase();if(!this.ok('in'+ip,40,6e5)||!this.ok('in'+k,10,6e5))return no('Too many tries. Wait ten minutes.',429);const o=this.q('SELECT * FROM u WHERE k=?',k)[0];if(!/^[0-9a-f]{64}$/.test(pw))return no('Bad request.');
   if(p=='/api/login')return o&&await sha(o.salt+pw)===o.h?this.start(o.id):no('That name and password do not match.',403);
   if(!o||await sha(o.salt+String(code).replace(/[^0-9a-f]/gi,'').toUpperCase())!==o.rc)return no('That name and recovery code do not match.',403);const s=rnd(16),rc=rnd(8).toUpperCase();this.q('UPDATE u SET salt=?,h=?,rc=? WHERE id=?',s,await sha(s+pw),await sha(s+rc),o.id);this.q('DELETE FROM s WHERE u=?',o.id);return this.start(o.id,{code:rc.match(/.{4}/g).join('-')})}
  if(p=='/api/board'&&!post){if(!this.top||Date.now()>this.top.t)this.top={t:Date.now()+3e4,j:this.q('SELECT b.u id,u.n,b.q u,b.p,b.m FROM b JOIN u ON u.id=b.u ORDER BY b.q DESC LIMIT 1000').map(o=>({...o,m:undefined,b:JSON.parse(o.m)}))};return J(this.top.j)}
  const me=await this.who(r);
  if(p=='/api/me'){if(!me)return J({me:null});const s=this.q('SELECT j json,at,sid FROM sv WHERE u=?',me.id)[0];return J({me:{id:me.id,n:me.n},save:s||null})}
  if(!me)return no('Log in first.',401);
  if(p=='/api/logout'&&post){this.q('DELETE FROM s WHERE h=?',me.h);return J({ok:1},200,{'set-cookie':'inf=; Path=/; Max-Age=0'})}
  if(p=='/api/delete'&&post){this.drop(me.id);return J({ok:1},200,{'set-cookie':'inf=; Path=/; Max-Age=0'})}
  if(p=='/api/save'&&post){if(!this.ok('sv'+me.id,30,6e4))return no('Slow down.',429);const v=await r.text();if(v.length>18e5)return no('Save too big.',413);const o=JSON.parse(v);if(typeof o.json!='string')return no('Bad request.');this.q('INSERT OR REPLACE INTO sv VALUES(?,?,?,?)',me.id,o.json,Math.min(Date.now()+6e4,+o.at||0),String(o.sid).slice(0,40));return J({ok:1})}
  if(p=='/api/board'&&post){if(!this.ok('bd'+me.id,10,6e4))return no('Slow down.',429);const v=await r.text();if(v.length>4000)return no('Bad request.');const o=JSON.parse(v),N=(x,m)=>Math.max(0,Math.min(m,Math.round(+x)||0));this.q('INSERT OR REPLACE INTO b VALUES(?,?,?,?)',me.id,N(o.u,71e6),N(o.p,2e4),JSON.stringify(o.b||null));this.top=null;return J({ok:1})}
  if(p=='/api/room'&&r.headers.get('upgrade')=='websocket'){const[a,b]=Object.values(new WebSocketPair());b.accept();this.join(b,me);return new Response(null,{status:101,webSocket:a})}
  return no('Not found.',404)}
 drop(id){for(const[t,c]of[['s','u'],['sv','u'],['b','u'],['u','id']])this.q(`DELETE FROM ${t} WHERE ${c}=?`,id);this.top=null;for(const o of this.live.values())if(o.u==id)this.bye(o,'gone')}
 bye(o,t){try{o.ws.send(JSON.stringify({t}));o.ws.close(1000,t)}catch(_){}this.leave(o)}
 leave(o){if(!this.live.delete(o.id))return;for(const q of this.live.values())if(q.w==o.w)q.gone.push(o.id);if(!this.live.size){clearInterval(this.tick);this.tick=null}}
 join(ws,me){for(const o of this.live.values())if(o.u==me.id)this.bye(o,'moved');let w=1;const n=k=>[...this.live.values()].filter(o=>o.w==k).length;while(n(w)>=CAP)w++;
  const o={id:'p'+this.next++,u:me.id,w,ws,s:{n:me.n},d:null,gone:[],c:0,t:0},near=[...this.live.values()].filter(q=>q.w==w);
  ws.send(JSON.stringify({t:'hi',id:o.id,w,p:Object.fromEntries(near.map(q=>[q.id,q.s]))}));this.live.set(o.id,o);o.d={n:me.n};
  ws.addEventListener('message',e=>{const t=Date.now();if(t>o.t){o.t=t+1e3;o.c=0}if(++o.c>25||typeof e.data!='string'||e.data.length>6000)return;let m;try{m=JSON.parse(e.data)}catch(_){return}if(!m||typeof m!='object'||Array.isArray(m))return;m.n=me.n;const s={...o.s,...m};if(Object.keys(s).length>24||JSON.stringify(s).length>9000)return;o.s=s;o.d={...o.d,...m}});
  const end=()=>this.leave(o);ws.addEventListener('close',end);ws.addEventListener('error',end);
  if(!this.tick)this.tick=setInterval(()=>this.flush(),200)}
 /* five times a second, everyone in a world gets what changed there */
 flush(){const by={};for(const o of this.live.values())if(o.d){(by[o.w]=by[o.w]||{})[o.id]=o.d;o.d=null}const out={};for(const o of[...this.live.values()]){const p=by[o.w];if(!p&&!o.gone.length)continue;let s;if(o.gone.length){s=JSON.stringify({t:'u',p:p||{},l:o.gone});o.gone=[]}else s=out[o.w]||(out[o.w]=JSON.stringify({t:'u',p}));try{o.ws.send(s)}catch(_){this.leave(o)}}}
}
const SETUP=`<!DOCTYPE html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Infinimon owner page</title><style>body{font:17px/1.5 system-ui,sans-serif;max-width:480px;margin:0 auto;padding:24px 18px;background:#ebe7ee;color:#1f1628}label{display:block;font-weight:700;margin:20px 0 6px}input{width:100%;font:inherit;padding:12px;border:2px solid #cfc6d6;border-radius:6px;background:#fff;color:inherit}button{font:inherit;font-weight:700;padding:13px 18px;border:0;border-radius:6px;background:#0b6566;color:#fff;margin:14px 8px 0 0}button.b{background:#cfc6d6;color:#1f1628}#m{font-weight:700;min-height:1.5em;margin-top:18px}</style><h1>Infinimon owner page</h1><p>Players so far: {{n}}</p><label for="k">Owner password</label><input id="k" type="password" autocomplete="current-password"><label for="r">Remove a player by name</label><input id="r" autocomplete="off"><button class="b" id="rm">Remove account</button><p id="m" role="status"></p><p><a href="/">Open the game</a></p><script>const $=i=>document.getElementById(i),go=async(p,b)=>{$('m').textContent='Working...';try{const r=await fetch('/setup/'+p,{method:'POST',headers:{'x-key':encodeURIComponent($('k').value)},body:b}),j=await r.json();$('m').textContent=j.error||'Done.'}catch(e){$('m').textContent='Could not reach the server.'}};$('rm').onclick=()=>{if($('r').value&&confirm('Remove '+$('r').value+' and their save for good?'))go('remove',$('r').value)}</script></html>`;
