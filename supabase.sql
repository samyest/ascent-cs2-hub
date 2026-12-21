-- Ascent · Sala Tática: banco do Supabase.
-- Rode este arquivo inteiro no SQL Editor do Supabase. Ele pode ser rodado de novo sem perder dados.
-- Depois, defina as senhas (veja o fim do arquivo e o README).

create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

/* ---------- Dados do time ---------- */
create table if not exists public.storage (
  key text primary key,
  value text,
  updated_at timestamptz default now()
);

-- A tabela fica fechada: o app só lê e grava pelas funções abaixo, que exigem login.
alter table public.storage enable row level security;
drop policy if exists "leitura publica" on public.storage;
drop policy if exists "insercao publica" on public.storage;
drop policy if exists "atualizacao publica" on public.storage;
drop policy if exists "exclusao publica" on public.storage;
revoke all on public.storage from anon, authenticated;

/* ---------- Senhas, sessões e tentativas ---------- */
-- As senhas ficam só como hash (bcrypt), nunca no código do app.
create table if not exists public.hub_config (
  id boolean primary key default true check (id),
  admin_nick text not null,
  admin_hash text not null,
  team_hash text not null
);

create table if not exists public.hub_sessions (
  token uuid primary key default gen_random_uuid(),
  nick text not null,
  player_id text,
  admin boolean not null default false,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '30 days'
);

create table if not exists public.hub_login_attempts (
  nick text not null,
  at timestamptz not null default now()
);

alter table public.hub_config enable row level security;
alter table public.hub_sessions enable row level security;
alter table public.hub_login_attempts enable row level security;
revoke all on public.hub_config, public.hub_sessions, public.hub_login_attempts from anon, authenticated;

/* ---------- Definir as senhas (só pelo SQL Editor) ---------- */
create or replace function public.hub_definir_senhas(p_admin_nick text, p_senha_admin text, p_senha_time text)
returns void
language plpgsql
security definer
set search_path = public, extensions
as $$
begin
  if coalesce(trim(p_admin_nick), '') = '' then
    raise exception 'Informe o nick do admin.';
  end if;
  if length(coalesce(p_senha_admin, '')) < 8 or length(coalesce(p_senha_time, '')) < 8 then
    raise exception 'Use senhas com pelo menos 8 caracteres.';
  end if;
  insert into hub_config (id, admin_nick, admin_hash, team_hash)
  values (true, lower(trim(p_admin_nick)), crypt(p_senha_admin, gen_salt('bf')), crypt(p_senha_time, gen_salt('bf')))
  on conflict (id) do update
    set admin_nick = excluded.admin_nick, admin_hash = excluded.admin_hash, team_hash = excluded.team_hash;
  -- Trocar as senhas desconecta todo mundo.
  delete from hub_sessions;
end;
$$;

/* ---------- Login ---------- */
-- Devolve { token, nick, playerId, admin } ou { error }.
-- Erros voltam como resposta, e não como exceção, para que a tentativa errada fique registrada.
create or replace function public.hub_login(p_nick text, p_senha text)
returns json
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  cfg hub_config;
  n text := lower(trim(coalesce(p_nick, '')));
  dados jsonb;
  elenco jsonb;
  jogador jsonb;
  tok uuid;
begin
  if n = '' then
    return json_build_object('error', 'Digite seu nick.');
  end if;

  select * into cfg from hub_config where id;
  if not found then
    return json_build_object('error', 'O login ainda não foi configurado. Veja o README.');
  end if;

  -- Limpeza do que já venceu.
  delete from hub_login_attempts where at < now() - interval '1 day';
  delete from hub_sessions where expires_at < now();

  -- Limite de tentativas: 10 erros por nick ou 50 no total, a cada 15 minutos.
  if (select count(*) from hub_login_attempts where nick = n and at > now() - interval '15 minutes') >= 10
     or (select count(*) from hub_login_attempts where at > now() - interval '15 minutes') >= 50 then
    return json_build_object('error', 'Muitas tentativas erradas. Espere 15 minutos.');
  end if;

  if n = cfg.admin_nick then
    if crypt(coalesce(p_senha, ''), cfg.admin_hash) <> cfg.admin_hash then
      insert into hub_login_attempts (nick) values (n);
      return json_build_object('error', 'Senha incorreta.');
    end if;
    insert into hub_sessions (nick, admin) values (cfg.admin_nick, true) returning token into tok;
    return json_build_object('token', tok, 'nick', cfg.admin_nick, 'playerId', null, 'admin', true);
  end if;

  if crypt(coalesce(p_senha, ''), cfg.team_hash) <> cfg.team_hash then
    insert into hub_login_attempts (nick) values (n);
    return json_build_object('error', 'Senha incorreta.');
  end if;

  select value::jsonb into dados from storage where key = 'cs2hub:data:v1';
  elenco := coalesce(dados -> 'players', '[]'::jsonb);
  select p into jogador from jsonb_array_elements(elenco) p where lower(p ->> 'name') = n limit 1;
  if jogador is null then
    return json_build_object('error', case
      when jsonb_array_length(elenco) = 0 then 'O elenco ainda não foi cadastrado. Entre com o login admin para cadastrar.'
      else 'Nick não encontrado no elenco. Fale com o admin do time.' end);
  end if;

  insert into hub_sessions (nick, player_id, admin)
  values (jogador ->> 'name', jogador ->> 'id', false) returning token into tok;
  return json_build_object('token', tok, 'nick', jogador ->> 'name', 'playerId', jogador ->> 'id', 'admin', false);
end;
$$;

create or replace function public.hub_logout(p_token uuid)
returns void
language sql
security definer
set search_path = public
as $$ delete from hub_sessions where token = p_token; $$;

/* ---------- Ler e gravar com sessão ---------- */
create or replace function public.hub_exigir_sessao(p_token uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not exists (select 1 from hub_sessions where token = p_token and expires_at > now()) then
    raise exception 'sessao_invalida' using errcode = '28000';
  end if;
end;
$$;

create or replace function public.hub_ler(p_token uuid, p_key text)
returns text
language plpgsql
security definer
set search_path = public
as $$
begin
  perform hub_exigir_sessao(p_token);
  if p_key not like 'cs2hub:%' then raise exception 'chave_invalida'; end if;
  return (select value from storage where key = p_key);
end;
$$;

create or replace function public.hub_gravar(p_token uuid, p_key text, p_value text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  perform hub_exigir_sessao(p_token);
  if p_key not like 'cs2hub:%' then raise exception 'chave_invalida'; end if;
  insert into storage (key, value, updated_at) values (p_key, p_value, now())
  on conflict (key) do update set value = excluded.value, updated_at = now();
end;
$$;

create or replace function public.hub_apagar(p_token uuid, p_key text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  perform hub_exigir_sessao(p_token);
  if p_key not like 'cs2hub:%' then raise exception 'chave_invalida'; end if;
  delete from storage where key = p_key;
end;
$$;

/* ---------- Quem pode chamar o quê ---------- */
revoke execute on function public.hub_definir_senhas(text, text, text) from public, anon, authenticated;
revoke execute on function public.hub_exigir_sessao(uuid) from public, anon, authenticated;
revoke execute on function public.hub_login(text, text) from public;
revoke execute on function public.hub_logout(uuid) from public;
revoke execute on function public.hub_ler(uuid, text) from public;
revoke execute on function public.hub_gravar(uuid, text, text) from public;
revoke execute on function public.hub_apagar(uuid, text) from public;
grant execute on function public.hub_login(text, text) to anon, authenticated;
grant execute on function public.hub_logout(uuid) to anon, authenticated;
grant execute on function public.hub_ler(uuid, text) to anon, authenticated;
grant execute on function public.hub_gravar(uuid, text, text) to anon, authenticated;
grant execute on function public.hub_apagar(uuid, text) to anon, authenticated;

/* ---------- Depois de rodar o arquivo ---------- */
-- Defina o nick do admin e as duas senhas, numa consulta separada no SQL Editor:
--   select hub_definir_senhas('nick-do-admin', 'senha-do-admin', 'senha-do-time');
-- Não salve essa linha preenchida em nenhum arquivo.
