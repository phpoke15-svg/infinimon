create schema if not exists game;
revoke all on schema game from public, anon, authenticated;
create table game.users(id uuid primary key default gen_random_uuid(), name text not null, k text not null unique, salt text not null, h text not null, rc text not null, act text not null default '', made timestamptz not null default now());
create table game.sessions(h text primary key, u uuid not null references game.users on delete cascade, at timestamptz not null default now());
create index on game.sessions(u);
create table game.saves(u uuid primary key references game.users on delete cascade, j text not null, at bigint not null, sid text not null);
create table game.board(u uuid primary key references game.users on delete cascade, q int not null, p int not null, b jsonb);
create index on game.board(q desc);
create table game.hits(k text primary key, n int not null, t timestamptz not null);
alter table game.users enable row level security; alter table game.sessions enable row level security; alter table game.saves enable row level security; alter table game.board enable row level security; alter table game.hits enable row level security;

create function game.sha(v text) returns text language sql immutable set search_path='' as $$ select encode(sha256(convert_to(v,'UTF8')),'hex') $$;
create function game.rnd() returns text language sql volatile set search_path='' as $$ select replace(gen_random_uuid()::text||gen_random_uuid()::text,'-','') $$;
create function game.err(m text) returns jsonb language sql immutable set search_path='' as $$ select jsonb_build_object('error',m) $$;
create function game.ip() returns text language sql stable set search_path='' as $$ select coalesce(h->>'cf-connecting-ip',split_part(h->>'x-forwarded-for',',',1),'?') from (select nullif(current_setting('request.headers',true),'')::jsonb h) x $$;
-- n tries per window for one key; false means slow down
create function game.ok(key text, lim int, win interval) returns boolean language plpgsql set search_path='' as $$
declare c int; begin
 insert into game.hits as x values(key,1,now()+win) on conflict(k) do update set n=case when x.t<now() then 1 else x.n+1 end, t=case when x.t<now() then now()+win else x.t end returning n into c;
 return c<=lim; end $$;
create function game.who(t text) returns uuid language sql stable set search_path='' as $$ select u from game.sessions where h=game.sha(t) and at>now()-interval '90 days' $$;
create function game.start(id uuid) returns text language plpgsql set search_path='' as $$
declare t text:=game.rnd(); begin
 insert into game.sessions(h,u) values(game.sha(t),id);
 delete from game.sessions where u=id and h not in (select h from game.sessions where u=id order by at desc limit 10);
 return t; end $$;
create function game.code() returns text language sql volatile set search_path='' as $$ select upper(left(replace(gen_random_uuid()::text,'-',''),12)||left(replace(gen_random_uuid()::text,'-',''),4)) $$;
create function game.pretty(c text) returns text language sql immutable set search_path='' as $$ select substr(c,1,4)||'-'||substr(c,5,4)||'-'||substr(c,9,4)||'-'||substr(c,13,4) $$;
create function game.bad(n text) returns boolean language sql immutable set search_path='' as $$ select lower(n)~r or translate(lower(n),'013457_','oieast')~r from (select 'fuck|shit|cunt|nigg|fagg|rape|nazi|hitler|porn|penis|vagina|bitch|whore|slut|kike|retard|pussy|admin|moderator' r) x $$;

create function public.inf_signup(n text, p text) returns jsonb language plpgsql security definer set search_path='' as $$
declare i uuid; s text:=game.rnd(); c text:=game.code(); begin
 if n is null or n!~'^[A-Za-z0-9_]{3,14}$' then return game.err('Names are 3 to 14 letters, numbers or underscores.'); end if;
 if game.bad(n) then return game.err('Please pick a different name.'); end if;
 if p is null or p!~'^[0-9a-f]{64}$' then return game.err('Bad request.'); end if;
 if not game.ok('try'||game.ip(),60,interval '1 hour') then return game.err('Too many tries. Wait an hour.'); end if;
 if exists(select 1 from game.users where k=lower(n)) then return game.err('That name is taken.'); end if;
 if not game.ok('new'||game.ip(),10,interval '1 hour') then return game.err('Too many new accounts from here. Try again in an hour.'); end if;
 delete from game.hits where t<now()-interval '1 day';
 insert into game.users(name,k,salt,h,rc) values(n,lower(n),s,game.sha(s||p),game.sha(s||c)) on conflict do nothing returning id into i;
 if i is null then return game.err('That name is taken.'); end if;
 return jsonb_build_object('t',game.start(i),'code',game.pretty(c)); end $$;

create function public.inf_login(n text, p text) returns jsonb language plpgsql security definer set search_path='' as $$
declare o game.users; begin
 if not (game.ok('in'||game.ip(),40,interval '10 minutes') and game.ok('in:'||left(lower(coalesce(n,'')),14),10,interval '10 minutes')) then return game.err('Too many tries. Wait ten minutes.'); end if;
 select * into o from game.users where k=lower(n);
 if o.id is null or p is null or game.sha(o.salt||p)<>o.h then return game.err('That name and password do not match.'); end if;
 delete from game.hits where k='in:'||lower(inf_login.n);
 return jsonb_build_object('t',game.start(o.id)); end $$;

create function public.inf_reset(n text, p text, code text) returns jsonb language plpgsql security definer set search_path='' as $$
declare o game.users; s text:=game.rnd(); c text:=game.code(); begin
 if not (game.ok('in'||game.ip(),40,interval '10 minutes') and game.ok('re:'||left(lower(coalesce(n,'')),14),10,interval '10 minutes')) then return game.err('Too many tries. Wait ten minutes.'); end if;
 if p is null or p!~'^[0-9a-f]{64}$' then return game.err('Bad request.'); end if;
 select * into o from game.users where k=lower(n);
 if o.id is null or game.sha(o.salt||upper(regexp_replace(coalesce(code,''),'[^0-9A-Fa-f]','','g')))<>o.rc then return game.err('That name and recovery code do not match.'); end if;
 update game.users set salt=s,h=game.sha(s||p),rc=game.sha(s||c) where id=o.id;
 delete from game.sessions where u=o.id;
 return jsonb_build_object('t',game.start(o.id),'code',game.pretty(c)); end $$;

-- pg is one open page. The newest page to open an account is the only one that can save to it
create function public.inf_me(t text, pg text default null) returns jsonb language plpgsql security definer set search_path='' as $$
declare i uuid:=game.who(t); r jsonb; begin
 if i is null then return jsonb_build_object('me',null); end if;
 if pg is not null then update game.users set act=left(pg,40) where id=i; update game.sessions set at=now() where h=game.sha(t); end if;
 select jsonb_build_object('me',jsonb_build_object('id',u.id,'n',u.name),'save',case when s.u is null then null else jsonb_build_object('json',s.j,'at',s.at,'sid',s.sid) end) into r from game.users u left join game.saves s on s.u=u.id where u.id=i;
 return r; end $$;

create function public.inf_save(t text, pg text, j text, at bigint, sid text) returns jsonb language plpgsql security definer set search_path='' as $$
declare i uuid:=game.who(t); begin
 if i is null then return game.err('Log in first.'); end if;
 if (select act from game.users where id=i) is distinct from left(pg,40) then return game.err('moved'); end if;
 if j is null or length(j)>1000000 or left(j,1)<>'{' then return game.err('That save is too big.'); end if;
 if not game.ok('sv'||i,20,interval '1 minute') then return game.err('Slow down.'); end if;
 insert into game.saves values(i,j,least(at,(extract(epoch from now())*1000)::bigint+60000),left(coalesce(sid,''),40)) on conflict(u) do update set j=excluded.j,at=excluded.at,sid=excluded.sid;
 return jsonb_build_object('ok',1); end $$;

create function public.inf_post(t text, u int, p int, b jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare i uuid:=game.who(t); begin
 if i is null then return game.err('Log in first.'); end if;
 if length(b::text)>4000 then return game.err('Bad request.'); end if;
 if not game.ok('bd'||i,10,interval '1 minute') then return game.err('Slow down.'); end if;
 insert into game.board values(i,greatest(0,least(coalesce(inf_post.u,0),71000000)),greatest(0,least(coalesce(inf_post.p,0),20000)),inf_post.b) on conflict on constraint board_pkey do update set q=excluded.q,p=excluded.p,b=excluded.b;
 return jsonb_build_object('ok',1); end $$;

create function public.inf_board() returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('id',x.u,'n',x.name,'u',x.q,'p',x.p,'b',x.b) order by x.q desc),'[]') from (select b.u,b.q,b.p,b.b,u.name from game.board b join game.users u on u.id=b.u order by b.q desc limit 200) x $$;
create function public.inf_logout(t text) returns jsonb language sql security definer set search_path='' as $$ with d as (delete from game.sessions where h=game.sha(t)) select '{"ok":1}'::jsonb $$;
create function public.inf_delete(t text) returns jsonb language sql security definer set search_path='' as $$ with d as (delete from game.users where id=game.who(t)) select '{"ok":1}'::jsonb $$;

revoke execute on all functions in schema game from public, anon, authenticated;
do $$ declare f text; begin foreach f in array array['inf_signup(text,text)','inf_login(text,text)','inf_reset(text,text,text)','inf_me(text,text)','inf_save(text,text,text,bigint,text)','inf_post(text,int,int,jsonb)','inf_board()','inf_logout(text)','inf_delete(text)'] loop
 execute 'revoke execute on function public.'||f||' from public, authenticated'; execute 'grant execute on function public.'||f||' to anon'; end loop; end $$;

-- First Discovery: the first account to hatch each body + signature part + element combination. Cosmetic only.
create table game.finds(k text primary key check (k ~ '^[a-z]{3,12}\.[1-4]\.([1-9]|1[0-4])\.(Fire|Water|Plant|Electric|Ice|Dark|Magic|Rock|Fighting)$'), u uuid references game.users on delete set null, at timestamptz not null default now());
alter table game.finds enable row level security;
create index finds_u on game.finds(u);
create function public.inf_find(t text, k text) returns jsonb language plpgsql security definer set search_path='' as $$
declare me uuid:=game.who(t); n int; begin
 if me is null then return game.err('Log in first.'); end if;
 if k is null or k !~ '^[a-z]{3,12}\.[1-4]\.([1-9]|1[0-4])\.(Fire|Water|Plant|Electric|Ice|Dark|Magic|Rock|Fighting)$' then return game.err('Unknown creature.'); end if;
 if not game.ok('find:'||me,60,interval '1 hour') then return game.err('Too many at once.'); end if;
 insert into game.finds(k,u) values($2,me) on conflict do nothing; get diagnostics n=row_count;
 return jsonb_build_object('first',n=1); end $$;
revoke all on game.finds from public, anon, authenticated;
revoke execute on function public.inf_find(text,text) from public, authenticated;
grant execute on function public.inf_find(text,text) to anon;

-- Factions. One dispatcher, inf_fac(token, action, body), always answers with the caller's fresh view.
-- The server decides: who may act, 3 attacks a day, at most a third of a floor per attack, daily point and gift caps, and who is owed a reward.
create table game.fac(id uuid primary key default gen_random_uuid(), name text not null, k text not null unique, code text not null unique, col int not null default 0, crest int not null default 0, open boolean not null default false, floor int not null default 1, hp int not null default 1000, bank bigint not null default 0, wk int not null default 0, wp int not null default 0, out uuid[] not null default '{}', made timestamptz not null default now());
create table game.mem(u uuid primary key references game.users on delete cascade, f uuid not null references game.fac on delete cascade, lead boolean not null default false, at timestamptz not null default now(), c jsonb not null default '[]', day date not null default current_date, n int not null default 0, dp int not null default 0, dg int not null default 0, nonce text, na timestamptz, nf int not null default 0, fl int not null default 0, wk int not null default 0, wp int not null default 0, got int not null default 0);
create index mem_f on game.mem(f); create index fac_top on game.fac(floor desc, hp);
create table game.gift(id bigint generated always as identity primary key, u uuid not null references game.users on delete cascade, fl int not null, name text not null);
create index gift_u on game.gift(u);
alter table game.fac enable row level security; alter table game.mem enable row level security; alter table game.gift enable row level security;
revoke all on game.fac, game.mem, game.gift from public, anon, authenticated;

create function game.week() returns int language sql stable set search_path='' as $$ select floor((extract(epoch from now())/86400+3)/7)::int $$;
-- bring one member and their faction up to today and this week
create function game.fac_tick(i uuid) returns void language plpgsql set search_path='' as $$
declare w int:=game.week(); g uuid; begin
 update game.mem set n=0,dp=0,dg=0,day=(now() at time zone 'utc')::date where u=i and day<>(now() at time zone 'utc')::date;
 update game.mem set wp=0,got=0,wk=w where u=i and wk<>w;
 select f into g from game.mem where u=i;
 update game.fac set wp=0,wk=w where id=g and wk<>w;
 if g is not null and not exists(select 1 from game.mem where f=g and lead) then update game.mem set lead=true where u=(select u from game.mem where f=g order by at limit 1); end if; end $$;
create function game.fac_state(i uuid) returns jsonb language sql stable set search_path='' as $$
 select jsonb_build_object('week',game.week(),'gifts',(select coalesce(jsonb_agg(jsonb_build_object('fl',g.fl,'n',g.name) order by g.id),'[]') from game.gift g where g.u=i),
  'f',(select jsonb_build_object('name',f.name,'code',f.code,'col',f.col,'crest',f.crest,'open',f.open,'floor',f.floor,'hp',f.hp,'bank',f.bank,'wp',case when f.wk=game.week() then f.wp else 0 end,
    'rank',(select count(*)+1 from game.fac x where x.floor>f.floor or x.floor=f.floor and x.hp<f.hp),
    'me',jsonb_build_object('id',i,'lead',m.lead,'left',3-m.n,'wp',m.wp,'got',m.got,'dp',m.dp,'dg',m.dg,'c',m.c),
    'mem',(select jsonb_agg(jsonb_build_object('id',q.u,'n',u.name,'lead',q.lead,'c',q.c,'wp',case when q.wk=game.week() then q.wp else 0 end) order by q.lead desc,q.at) from game.mem q join game.users u on u.id=q.u where q.f=f.id))
   from game.mem m join game.fac f on f.id=m.f where m.u=i)) $$;
create function game.fac_pts(i uuid, v int) returns void language plpgsql set search_path='' as $$ begin
 update game.mem set wp=wp+v where u=i; update game.fac set wp=wp+v where id=(select f from game.mem where u=i); end $$;
create function game.fac_code() returns text language sql volatile set search_path='' as $$ select string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789',1+(get_byte(decode(replace(gen_random_uuid()::text,'-',''),'hex'),x)%32),1),'') from unnest(array[0,1,2,3,4,5,10]) x $$;

create function game.fac_enter(i uuid, a text, b jsonb) returns jsonb language plpgsql set search_path='' as $$
declare m game.mem; g game.fac; s text; begin
  select * into m from game.mem where u=i;
  if m.u is not null then return game.err('You are already in a faction.'); end if;
  if not game.ok('facj'||i,12,interval '1 day') then return game.err('You have changed factions a lot today. Try tomorrow.'); end if;
  if a='make' then
   s:=regexp_replace(btrim(coalesce(b->>'name','')),' +',' ','g');
   if s!~'^[A-Za-z0-9 ]{3,18}$' then return game.err('Names are 3 to 18 letters, numbers or spaces.'); end if;
   if game.bad(replace(s,' ','')) then return game.err('Please pick a different name.'); end if;
   delete from game.fac f where not exists(select 1 from game.mem q where q.f=f.id);
   insert into game.fac(name,k,code,col,crest,open,wk) values(s,lower(replace(s,' ','')),game.fac_code(),greatest(0,least(7,coalesce((b->>'col')::int,0))),greatest(0,least(7,coalesce((b->>'crest')::int,0))),coalesce((b->>'open')::boolean,false),game.week()) on conflict do nothing returning * into g;
   if g.id is null then return game.err('That name is taken.'); end if;
  else
   select * into g from game.fac where code=upper(regexp_replace(coalesce(b->>'code',''),'[^A-Za-z0-9]','','g')) for update;
   if g.id is null then return game.err('No faction has that code.'); end if;
   if i=any(g.out) then return game.err('The leader of that faction has removed you.'); end if;
   if (select count(*) from game.mem where f=g.id)>=30 then return game.err('That faction is full.'); end if;
  end if;
  insert into game.mem(u,f,lead,wk,day) values(i,g.id,a='make',game.week(),(now() at time zone 'utc')::date);
  if a='join' then update game.mem set n=3 where u=i and not game.ok('facd'||i,1,interval '20 hours'); else perform game.ok('facd'||i,1,interval '20 hours'); end if;
  return game.fac_state(i);
end $$;
create function game.fac_hit(i uuid, b jsonb) returns jsonb language plpgsql set search_path='' as $$
declare m game.mem; g game.fac; d int; r jsonb; begin
  select * into m from game.mem where u=i; select * into g from game.fac where id=m.f;
  if m.nonce is null or m.nonce<>coalesce(b->>'go','') then return game.err('That attack has already been counted.'); end if;
  update game.mem set nonce=null where u=i;
  if m.na<now()-interval '30 minutes' or m.na>now()-interval '4 seconds' then return '{"late":true}'; end if;
  d:=greatest(0,least(334,coalesce((b->>'d')::numeric,0)::int));
  perform game.fac_pts(i,10+d/10);
  if m.nf<>g.floor then r:=jsonb_build_object('fell',true); if m.fl<>m.nf then insert into game.gift(u,fl,name) values(i,m.nf,g.name); update game.mem set fl=m.nf where u=i; end if;
  else
   update game.mem set fl=g.floor where u=i;
   if d>=g.hp then
    insert into game.gift(u,fl,name) select q.u,g.floor,g.name from game.mem q where q.f=g.id and q.fl=g.floor;
    update game.fac set floor=floor+1,hp=1000 where id=g.id; r:=jsonb_build_object('clear',g.floor,'d',d);
   else update game.fac set hp=hp-d where id=g.id; r:=jsonb_build_object('d',d); end if;
  end if;
  return r; end $$;
create function game.fac_lead(i uuid, a text, b jsonb) returns jsonb language plpgsql set search_path='' as $$
declare m game.mem; g game.fac; begin
 select * into m from game.mem where u=i; select * into g from game.fac where id=m.f;
 if a='leave' then
  delete from game.mem where u=i;
  if not exists(select 1 from game.mem where f=g.id) then delete from game.fac where id=g.id;
  elsif m.lead then update game.mem set lead=true where u=(select u from game.mem where f=g.id order by at limit 1); end if;
 elsif a in('kick','open','lead') then
  if not m.lead then return game.err('Only the leader can do that.'); end if;
  if a='open' then update game.fac set open=coalesce((b->>'v')::boolean,false) where id=g.id;
  else
   if (b->>'id')::uuid=i or not exists(select 1 from game.mem where u=(b->>'id')::uuid and f=g.id) then return game.err('They are not in your faction.'); end if;
   if a='kick' then delete from game.mem where u=(b->>'id')::uuid; update game.fac set out=(array_append(out,(b->>'id')::uuid))[greatest(1,cardinality(out)-198):],code=game.fac_code() where id=g.id;
   else update game.mem set lead=(u=(b->>'id')::uuid) where f=g.id; end if;
  end if;
 end if;
 return '{}'; end $$;
create function public.inf_fac(t text, a text, b jsonb default '{}') returns jsonb language plpgsql security definer set search_path='' as $$
declare i uuid:=game.who(t); m game.mem; g game.fac; v int; s text; d int; x jsonb; r jsonb:='{}'; begin
 if i is null then return game.err('Log in first.'); end if;
 b:=coalesce(b,'{}'); if length(b::text)>9000 or jsonb_typeof(b)<>'object' then return game.err('Bad request.'); end if;
 if not game.ok('fac'||i,60,interval '1 minute') then return game.err('Slow down.'); end if;
 perform game.fac_tick(i);
 if a='list' then return jsonb_build_object('list',(select coalesce(jsonb_agg(y),'[]') from (select jsonb_build_object('id',case when f.open then f.code end,'name',f.name,'col',f.col,'crest',f.crest,'floor',f.floor,'hp',f.hp,'n',(select count(*) from game.mem q where q.f=f.id)) y from game.fac f order by f.floor desc,f.hp,f.made limit 50) z)); end if;
 select * into m from game.mem where u=i for update;
 if a='make' or a='join' then
  return game.fac_enter(i,a,b);
 end if;
 if a='claim' then
  with q as (delete from game.gift where u=i returning fl) select coalesce(jsonb_agg(q.fl),'[]') into x from q;
  return game.fac_state(i)||jsonb_build_object('won',x);
 end if;
 if a='get' then return game.fac_state(i); end if;
 if m.u is null then return game.err('You are not in a faction.'); end if;
 select * into g from game.fac where id=m.f for update;
 if a='champ' then
  x:=b->'c'; if x is null or jsonb_typeof(x)<>'array' or jsonb_array_length(x)>3 or length(x::text)>4000 then return game.err('Bad request.'); end if;
  update game.mem set c=x where u=i;
 elsif a='go' then
  if m.n>=3 then return game.err('You have used all three attacks today.'); end if;
  s:=game.rnd(); update game.mem set n=n+1,nonce=s,na=now(),nf=g.floor where u=i; r:=jsonb_build_object('go',s,'floor',g.floor,'hp',g.hp);
 elsif a='hit' then
  r:=game.fac_hit(i,b); if r?'error' then return r; end if;
 elsif a='pts' then
  v:=greatest(0,least(60-m.dp,coalesce((b->>'n')::numeric,0)::int)); update game.mem set dp=dp+v where u=i; perform game.fac_pts(i,v);
 elsif a='give' then
  v:=greatest(0,least(5000-m.dg,coalesce((b->>'n')::numeric,0)::int)); if v=0 then return game.err('You have given all you can today.'); end if;
  update game.mem set dg=dg+v where u=i; update game.fac set bank=bank+v where id=g.id; r:=jsonb_build_object('gave',v);
 elsif a='week' then
  v:=(b->>'i')::int; if v is null or v<0 or v>2 then return game.err('Bad request.'); end if;
  if m.wp<20 then return game.err('Earn 20 points yourself this week first.'); end if;
  if m.got&(1<<v)<>0 then return game.err('You already opened that one.'); end if;
  if g.wp<(v+1)*(120+80*(select count(*) from game.mem where f=g.id))/3 then return game.err('The faction is not there yet.'); end if;
  update game.mem set got=got|(1<<v) where u=i; r:=jsonb_build_object('chest',v);
 elsif a in('leave','kick','open','lead') then r:=game.fac_lead(i,a,b); if r?'error' then return r; end if;
 else return game.err('Bad request.'); end if;
 return game.fac_state(i)||r;
exception when invalid_text_representation or numeric_value_out_of_range then return game.err('Bad request.'); end $$;
revoke execute on all functions in schema game from public, anon, authenticated;
revoke execute on function public.inf_fac(text,text,jsonb) from public, authenticated;
grant execute on function public.inf_fac(text,text,jsonb) to anon;

-- Players online right now, worldwide. Each open game checks in once a minute with a random id that changes every visit. No names or accounts are stored here.
create table game.online(p text primary key, at timestamptz not null default now());
create index online_at on game.online(at);
alter table game.online enable row level security;
revoke all on game.online from public, anon, authenticated;
create function public.inf_ping(p text, bye boolean default false) returns jsonb language plpgsql security definer set search_path='' as $$
declare n int; begin
 if p is null or p !~ '^[0-9a-f]{24}$' then return game.err('Bad id.'); end if;
 if bye then delete from game.online o where o.p=inf_ping.p;
 elsif game.ok('ping:'||game.ip(),30,interval '1 minute') then
  insert into game.online as o(p,at) values(inf_ping.p,now()) on conflict on constraint online_pkey do update set at=now();
  if random()<.05 then delete from game.online o where o.at<now()-interval '10 minutes'; end if;
 end if;
 select count(*) into n from game.online o where o.at>now()-interval '150 seconds';
 return jsonb_build_object('n',n); end $$;
revoke execute on function public.inf_ping(text,boolean) from public, authenticated;
grant execute on function public.inf_ping(text,boolean) to anon;
