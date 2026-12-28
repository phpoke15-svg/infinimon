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
